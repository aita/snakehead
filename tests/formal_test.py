# SPDX-License-Identifier: MIT
"""What is proved in Rocq (formal/), run on the compiler's HIR by snakehead-formal (compiler/formal;
`dune build compiler/formal/main.exe`, which needs zarith).

tests/formal/*.py against their *.txt, the expected `snakehead-formal check` output, and each of
them that `snakehead-formal interp` runs against CPython (stdout and exit status). With --corpus,
also every program of tests/cases, tests/expect, tests/ranges, tests/infer and tests/corpus (the last not run).
In none of them may

- the verified checker reject a function for its own statements, or a generic function checked once for every type;
- the inference proved sound type a function otherwise than the compiler (its unannotated locals,
  parameters and return types inferred again: snakehead-formal infer);
- a function's own statements raise a class its raise set misses (its opaque parts taken to raise
  nothing, the functions it calls what the compiler says);
- a function's own statements let an object the compiler places in a frame escape, or read one after
  a loop reuses its storage;
- a function change an object, print or allocate where the compiler says it does not;
- a class leave a field unset that the compiler reads without a test;
- an integer be given back early, or a str grow in place, while something else holds it;
- an int local or expression have a value outside the range the compiler gives it, with big integers
  and with --no-bigint, where an int wraps;
- the verified interpreter print what CPython does not, or end otherwise. A tests/expect program where
  Snakehead stops and CPython does not (SPEC.md 4.3's rows, 8.1's machine-dependent limits) is held
  to its `# expect:` line instead, as tests/expect_test.py holds the compiled program: the
  interpreter stops with that text (and not its `# expect-not:`), with the compiled program's
  output and exit status (built with `snakehead build`).

A program that snakehead-formal does not take must be one the compiler rejects too, and the counts of
what is verified may not fall below FLOOR.

Then `snakehead-formal types` on each program of tests/infer, what it says against
tests/formal/verified_infer.txt; none may fail.

--hint-free runs the verified inference on the programs with their hints taken out, which is
where it has most to infer: no function may be typed otherwise than by the compiler.

    python tests/formal_test.py [--update] [--corpus] [--hint-free] [--reasons] [--jobs N] [--snakehead PATH]
                                [--formal PATH] [--python PATH]
"""
import argparse
import os
import re
import signal
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


# What --corpus verifies at least, a little under what it does: a change that puts functions outside
# what is verified has to say so here. Raise it as the figures grow.
FLOOR = {"accepted": 5650, "verified": 1930, "frames": 4980, "level": 1210, "noalloc": 600, "classes": 790,
         "owners": 210, "once": 875, "ranged": 3180, "range_exprs": 28300, "ranged_wrapping": 3150, "runs": 565, "same": 6200, "holes": 2250}


def formal(exe: Path, command: str, f: Path | str, cwd: Path | None = None, *options: str) -> subprocess.CompletedProcess:
    return subprocess.run([str(exe), command, str(f), *options], capture_output=True, text=True, cwd=cwd)


def check(exe: Path, f: Path) -> subprocess.CompletedProcess:
    return formal(exe, "check", f)


def infer_check(exe: Path, f: Path) -> subprocess.CompletedProcess:
    """Inference proved sound in Rocq against the compiler's types."""
    return formal(exe, "infer", f)


def died(r: subprocess.CompletedProcess) -> bool:
    """The run ended by a signal or an OCaml exception, and not with an answer (0 or 1)."""
    return r.returncode not in (0, 1) or "Fatal error: exception" in r.stderr


def inferred_counts(r: subprocess.CompletedProcess) -> tuple[int, int, int]:
    """(functions inferred the same, of them with holes to infer, of those with no part typed by
    the compiler) of a `snakehead-formal infer` run."""
    m = re.search(r"formal inference: (\d+) the same \((\d+) with holes inferred, (\d+) of them with no part typed by the compiler\)", r.stdout)
    return (int(m.group(1)), int(m.group(2)), int(m.group(3))) if m else (0, 0, 0)


def program_env(f: Path) -> dict[str, str]:
    """The environment variables a program's leading comment lines set, for both runs, as
    tests/corpus_test.py (`# env: NAME=VALUE ...`) and tests/expect_test.py (`# expect-env:
    NAME=VALUE`) run it: SNAKEHEAD_MAX_WORKERS=0 runs jobs at their submit."""
    out: dict[str, str] = {}
    for line in f.read_text(encoding="utf-8").splitlines():
        if not line.startswith("#"):
            break
        m = re.match(r"# (?:env|expect-env): (.+)$", line)
        if m:
            for item in m.group(1).split():
                name, _, value = item.partition("=")
                out[name] = value
    return out


def interp(exe: Path, f: Path) -> subprocess.CompletedProcess:
    """snakehead-formal interp's run of f. A program the interpreter does not run alone that calls a
    host's C++ (a stub beside it) runs replaying the host: the compiled program, built by
    `snakehead-formal build`, writes what crosses the host boundary, and the interpreter takes the host's
    part from it (its run then carries the compiled program's output and exit status)."""
    r = subprocess.run([str(exe), "interp", str(f)], capture_output=True, text=True, timeout=120,
                       env={**os.environ, **program_env(f)}, encoding="utf-8", errors="replace")
    if r.returncode == 2 and any(f.parent.glob("*.snkstub")):
        return replayed(exe, f) or r
    return r


def replayed(exe: Path, f: Path) -> subprocess.CompletedProcess | None:
    env = {**os.environ, **program_env(f)}
    with tempfile.TemporaryDirectory() as out:
        b = subprocess.run([str(exe), "build", str(f), "--modules", "-o", out],
                           capture_output=True, text=True, timeout=600, cwd=f.parent)
        if b.returncode != 0:
            return None
        program = b.stdout.strip().splitlines()[-1]
        trace = str(Path(out) / "host.trace")
        c = subprocess.run([program], capture_output=True, text=True, timeout=120, cwd=f.parent,
                           env={**env, "SNAKEHEAD_HOST_TRACE": trace}, encoding="utf-8", errors="replace")
        r = subprocess.run([str(exe), "interp", str(f)], capture_output=True, text=True, timeout=120,
                           env={**env, "SNAKEHEAD_INTERP_REPLAY": trace}, encoding="utf-8", errors="replace")
    r.compiled = (c.stdout.replace("\r\n", "\n"), c.returncode)  # type: ignore[attr-defined]
    return r


def expect_header(f: Path, key: str) -> str | None:
    """A tests/expect program's `# KEY: TEXT` header line (tests/expect_test.py's)."""
    for line in f.read_text(encoding="utf-8").splitlines():
        if not line.startswith("#"):
            break
        if line.startswith(f"# {key}: "):
            return line[len(key) + 4:]
    return None


def stops_as_expected(r: subprocess.CompletedProcess, f: Path, snakehead: Path) -> bool:
    """The interpreter's run r stops as f's `# expect:` line says the compiled program stops, and
    as the compiled program (`snakehead run`): its output and exit status."""
    if f.parent.parent != ROOT / "tests" / "expect":
        return False
    expected, expected_not = expect_header(f, "expect"), expect_header(f, "expect-not")
    if expected is None or r.returncode == 0 or expected not in r.stderr or (expected_not is not None and expected_not in r.stderr):
        return False
    if hasattr(r, "compiled"):   # replayed: the compiled program has run
        return r.compiled == (r.stdout, r.returncode)
    with tempfile.TemporaryDirectory() as out:
        b = subprocess.run([str(snakehead), "build", str(f), "-o", out], capture_output=True, text=True, timeout=600)
        if b.returncode != 0:
            return False
        exe = b.stdout.strip().splitlines()[-1]
        c = subprocess.run([exe], capture_output=True, text=True, timeout=120, cwd=f.parent,
                           env={**os.environ, **program_env(f)}, encoding="utf-8", errors="replace")
    return (c.stdout.replace("\r\n", "\n"), c.returncode) == (r.stdout, r.returncode)


def oracle(r: subprocess.CompletedProcess, python: str, f: Path, snakehead: Path) -> tuple[str, str | None]:
    """("cpython" or "expect", None) when the verified interpreter (its run r) agrees with CPython
    on f, or stops as f's `# expect:` line says; else ("", how they differ)."""
    if r.returncode < 0 and r.returncode != -signal.SIGINT or "Fatal error: exception" in r.stderr:
        return ("", f"interp died (exit {r.returncode}):\n{r.stderr}")
    # CPython runs the program with the snakehead shim, as tests/corpus_test.py does
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat"), "PYTHONHASHSEED": "0", **program_env(f)}
    c = subprocess.run([python, str(f)], capture_output=True, text=True, timeout=120, cwd=f.parent, env=env,
                       encoding="utf-8", errors="replace")
    if (r.stdout, r.returncode) == (c.stdout, c.returncode):
        return ("cpython", None)
    if stops_as_expected(r, f, snakehead):
        return ("expect", None)
    return ("", f"interp (exit {r.returncode}):\n{r.stdout}{r.stderr}"
                f"CPython (exit {c.returncode}):\n{c.stdout}{c.stderr}")


def differs(r: subprocess.CompletedProcess, python: str, f: Path, snakehead: Path) -> str | None:
    """None when the verified interpreter (its run r) agrees with CPython on f, or with its
    `# expect:` line; else how they differ."""
    return oracle(r, python, f, snakehead)[1]


def verified_infer(exe: Path, update: bool) -> int:
    """`snakehead-formal types` on the programs of tests/infer (written without hints): what it says
    against tests/formal/verified_infer.txt; none may stop."""
    got = ""
    for f in sorted((ROOT / "tests" / "infer").glob("*.py")):
        r = formal(exe, "types", f.relative_to(ROOT), ROOT)
        lines = r.stdout.splitlines() + [l for l in r.stderr.splitlines() if ": error: " in l]
        got += f"{f.name}: exit {r.returncode}\n" + "".join("  " + l.replace("\\", "/") + "\n" for l in lines)
    expected = ROOT / "tests" / "formal" / "verified_infer.txt"
    # every program of tests/infer is typed (even with --update, which must not take a stop in)
    if re.search(r": exit (?!0$)", got, re.M):
        print(f"FAIL snakehead-formal types stops on a program of tests/infer\n{got}")
        return 1
    if update:
        expected.write_text(got, encoding="utf-8", newline="\n")
        return 0
    if got != expected.read_text(encoding="utf-8"):
        print(f"FAIL snakehead-formal types on tests/infer\n{got}")
        return 1
    print("snakehead-formal types on tests/infer as expected")
    return 0


def controls(exe: Path) -> int:
    """The checks refuse what is wrong: every range of the compiler's narrower by one at one end, with
    big integers and without (but where its own is wider than the rules', as many as WIDER says); a
    raise set that leaves out a class the function itself raises, beside an opaque part; parameters
    said to be lent that a function keeps."""
    failed = 0
    programs = sorted((ROOT / "tests" / "formal").glob("*.py")) + sorted((ROOT / "tests" / "ranges").glob("*.py"))
    for mode in ([], ["--no-bigint"]):
        total: Counter[str] = Counter()
        for f in programs:
            r = formal(exe, "narrow", f, None, *mode)
            m = re.search(r"^ranges narrower by one: (\d+) of (\d+) ends of locals refused, (\d+) of (\d+) ends of expressions$", r.stdout, re.M)
            if died(r) or not m:
                print(f"FAIL {f.name}: narrow{' --no-bigint' if mode else ''}\n{r.stdout}{r.stderr}")
                failed += 1
                continue
            a, b, c, d = map(int, m.groups())
            total.update(locals=b, expressions=d)
            if b - a > WIDER.get((f.name, bool(mode)), 0) or c != d:
                print(f"FAIL {f.name}{' --no-bigint' if mode else ''}: a range narrower by one passes: {m.group(0)}")
                failed += 1
        if total["locals"] < 130 or total["expressions"] < 1500:
            print(f"FAIL ranges narrower by one: only {dict(total)} tried")
            failed += 1
    own = ROOT / "tests" / "formal" / "own_claims.py"
    generators = ROOT / "tests" / "formal" / "generic_generators.py"
    for program, options, line in ((own, ["--forget-raise", "ValueError"], "check: accepted with 1 opaque part, but RAISES ValueError beyond"),
                                   (own, ["--lend-all"], "a FRAME OBJECT MAY ESCAPE"),
                                   (generators, ["--wrong-yield"], "evens: REJECTED")):
        r = formal(exe, "check", program, None, *options)
        if r.returncode != 1 or line not in r.stdout:
            print(f"FAIL {program.name}: check {' '.join(options)} passes (exit {r.returncode})\n{r.stdout}{r.stderr}")
            failed += 1
    if not failed:
        print("the controls are refused: ranges narrower by one, a raise left out, parameters said to be lent, a yield of another type")
    return failed


# The locals' ends that pass narrower by one: the compiler's range is wider than the rules' there.
WIDER = {("examples.py", False): 1}


def corpus_program(snakehead: Path, exe: Path, python: str, f: Path) -> tuple[Counter[str], Counter[str], str]:
    """The gate on one program: its counts ("failed" among them), why its functions are outside the
    slice, and what to print."""
    n: Counter[str] = Counter()
    why: Counter[str] = Counter()
    out = ""
    r = check(exe, f)
    # an opaque part's verdicts: verified alone, or given the compiler's summaries of it
    given = "verified given the compiler's"
    n["accepted"] = r.stdout.count(": accepted")
    n["opaque"] = len(re.findall(r": accepted with \d+ opaque part", r.stdout))
    n["rejected"] = r.stdout.count(": REJECTED")
    for m in re.finditer(r": outside the slice \((.*)\)$", r.stdout, re.M):
        n["outside"] += 1
        # not a refusal: what the checker cannot type may be the opaque part's worst case
        n["opaque_rejected"] += m.group(1).startswith("rejected by the verified checker")
        why[m.group(1)] += 1
    n["trusted_r"] = r.stdout.count("raise set " + given)
    # the frame sites in loops whose storage each iteration reuses
    for m in re.finditer(r"storage reused in a loop (verified|not verified).*\((\d+) sites?\)", r.stdout):
        n["reused" if m.group(1) == "verified" else "reused_not"] += int(m.group(2))
    # the compiler's side-effect levels below Heap, and its word that a function allocates nothing
    for k, words in (("level", "(?:pure|changing no object)"), ("noalloc", "allocating nothing")):
        for m in re.finditer(rf", {words} (verified given|verified|not verified)", r.stdout):
            n[k + {"verified": "", "verified given": "_given", "not verified": "_not"}[m.group(1)]] += 1
    # the classes whose fields are all set before they are read, but those the compiler tests
    n["classes"] = len(re.findall(r"^class .*: every field set before it is read.*, verified$", r.stdout, re.M))
    n["owners"] = len(re.findall(r": (?:integers given back early|strs that grow in place) .*, verified$", r.stdout, re.M))
    # the generic functions checked once, their type parameters abstract; the others per instance
    for m in re.finditer(r"^generic .*: checked (once|per instance)", r.stdout, re.M):
        n["once" if m.group(1) == "once" else "per_instance"] += 1
    # the ranges the compiler gives the ints
    if m := re.search(r"^int ranges: (\d+) functions? verified \((\d+) locals? with a range, (\d+) expressions?\)$", r.stdout, re.M):
        n["ranged"], n["range_locals"], n["range_exprs"] = map(int, m.groups())
    n["trusted_f"] = r.stdout.count("frame placement " + given)
    n["raises_not"] = r.stdout.count("raise set not verified")
    n["frames_not"] = r.stdout.count("frame placement not verified")
    # programs: whose every function is in the slice and holds; none given the compiler's word for an
    # opaque part; with no opaque part at all
    if f.parent == ROOT / "tests" / "cases" and r.returncode == 0:
        n["cases"] = 1
        if ": outside the slice (" not in r.stdout and "beyond the limits" not in r.stdout and " not verified" not in r.stdout:
            n["cases_whole"] = 1
            n["cases_alone"] = int(given not in r.stdout)
            n["cases_plain"] = int(" opaque part" not in re.sub(r"^(?:generic|formal:) .*$", "", r.stdout, flags=re.M))
    n["verified"] = r.stdout.count("raise set verified") - r.stdout.count("raise set " + given)
    n["frames"] = (r.stdout.count(": accepted") - r.stdout.count("FRAME OBJECT MAY ESCAPE")
                   - r.stdout.count("frame placement not verified") - r.stdout.count("frame placement " + given))
    if died(r) or any(w in r.stdout for w in ("REJECTED", "RAISES", "FRAME", "A FIELD MAY", "AN OBJECT MAY", "AN INT ", "beyond the compiler's word")):
        n["failed"] += 1
        return n, why, f"FAIL {f.relative_to(ROOT)} (exit {r.returncode})\n{r.stderr}{r.stdout}"
    if r.returncode != 0:  # a program the compiler rejects (run as a module of another)
        c = subprocess.run([str(snakehead), "check", "--no-ast-compare", str(f)], capture_output=True, text=True)
        if c.returncode != 1 or ": error: " not in c.stderr:
            n["failed"] += 1
            return n, why, f"FAIL {f.relative_to(ROOT)}: snakehead-formal stops on what the compiler takes\n{r.stderr}{r.stdout}"
        n["not_programs"] += 1
        return n, why, out
    # the ranges once more, of ints that wrap (a literal past 64 bits is an error there)
    w = formal(exe, "check", f, None, "--no-bigint")
    if m := re.search(r"^int ranges: (\d+) functions? verified", w.stdout, re.M):
        n["ranged_wrapping"] = int(m.group(1))
    if died(w) or "AN INT " in w.stdout:
        out += f"FAIL {f.relative_to(ROOT)}: a range with --no-bigint\n{w.stderr}{w.stdout}"
        n["failed"] += 1
    i = infer_check(exe, f)
    if died(i) or "DIFFERENT" in i.stdout:
        out += f"FAIL {f.relative_to(ROOT)}: the verified inference and the compiler's types differ\n{i.stderr}{i.stdout}"
        n["failed"] += 1
    # snakehead-formal types would stop where the verified inference finds no type (tests/infer's
    # are held to tests/formal/verified_infer.txt instead)
    elif ": not inferred" in i.stdout and f.parent != ROOT / "tests" / "infer":
        out += f"FAIL {f.relative_to(ROOT)}: the verified inference finds no type (snakehead-formal types stops)\n{i.stdout}"
        n["failed"] += 1
    # what the compiler's (unverified) inference still fills, outside the verified slice
    n["left"] = len(re.findall(r"^left to the compiler's inference", i.stdout, re.M))
    n["same"], n["holes"], n["whole"] = inferred_counts(i)
    # not run: the demos, which are long, and the range rules' ints that wrap, which are not CPython's
    if f.parent in (ROOT / "tests" / "corpus", ROOT / "tests" / "ranges" / "no_bigint"):
        return n, why, out
    i = interp(exe, f)
    if i.returncode != 2:
        n["runs"] += 1
        how, d = oracle(i, python, f, snakehead)
        n["by_expect"] += how == "expect"
        if d is not None:
            out += f"FAIL {f.relative_to(ROOT)}: the verified interpreter and CPython differ\n{d}"
            n["failed"] += 1
    return n, why, out


# What the verified inference types otherwise than the compiler on a program without its hints:
# typing.cast, which the HIR does not keep (the value is one already), so that the verified
# inference finds the value's own, narrower type.
NARROWER = {("typing_cast.py", "pick"), ("typing_cast.py", "maybe"), ("typing_cast.py", "widen"), ("typing_cast.py", "describe")}


def hint_free(snakehead: Path, exe: Path, jobs: int, reasons: bool) -> int:
    """`snakehead-formal infer` on the test programs with their hints taken out (as tests/infer_roundtrip_test.py
    takes them, as many as the compiler still infers): how much of what a program leaves to
    inference the verified one types, the same as the compiler's."""
    import infer_roundtrip_test as roundtrip

    n: Counter[str] = Counter()
    why: Counter[str] = Counter()
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        def one(f: Path) -> tuple[Path, str]:
            out = Path(tmp) / f.parent.name / f.name
            out.parent.mkdir(exist_ok=True)
            st = roundtrip.Stripper(f.read_text(encoding="utf-8"))

            def checks(units: list[roundtrip.Unit]) -> bool:
                out.write_text(st.stripped(units), encoding="utf-8", newline="\n")
                return subprocess.run([str(snakehead), "check", "--no-ast-compare", out.name], capture_output=True, cwd=out.parent).returncode == 0

            def most(kept: list[roundtrip.Unit], units: list[roundtrip.Unit]) -> list[roundtrip.Unit]:
                if not units or checks(kept + units):
                    return kept + units
                half = len(units) // 2
                return kept if half == 0 else most(most(kept, units[:half]), units[half:])

            if not checks([]) or not checks(most([], st.units)):
                return f, ""
            r = formal(exe, "infer", out.name, out.parent)
            return f, f"{f.name}: DIFFERENT: died (exit {r.returncode}) {r.stderr}" if died(r) else r.stdout

        programs = [f for d in ("cases", "infer", "corpus") for f in sorted((ROOT / "tests" / d).glob("*.py"))]
        with ThreadPoolExecutor(jobs) as pool:
            for f, out in pool.map(one, programs):
                a, b, c = inferred_counts(subprocess.CompletedProcess([], 0, out, ""))
                n["same"] += a
                n["holes"] += b
                n["whole"] += c
                verdicts = dict(re.findall(r"^(.+?): ((?:outside the slice|not inferred).*)$", out, re.M))
                n["not inferred"] += sum(v.startswith("not inferred") for v in verdicts.values())
                for name, k in re.findall(r"^left to the compiler's inference: (.+) \((\d+) types?\)$", out, re.M):
                    n["left"] += 1
                    n["types"] += int(k)
                    why[verdicts.get(name, "no function of the slice")] += int(k)
                for name, what in re.findall(r"^(.+?): DIFFERENT: (.*)$", out, re.M):
                    if (f.name, name) not in NARROWER:
                        print(f"FAIL {f.relative_to(ROOT)} without its hints: {name}: {what}")
                        failed += 1
    print(f"without hints: {len(programs)} programs, {n['same']} functions typed the same by the verified inference "
          f"({n['holes']} with something to infer, {n['whole']} of them with no part typed by the compiler), {n['not inferred']} not inferred, "
          f"{n['left']} definitions ({n['types']} types) left to the compiler's inference")
    if reasons:
        for w, k in why.most_common():
            print(f"{k:5} {w}")
    return failed


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    ap.add_argument("--formal", type=Path, default=ROOT / "_build" / "default" / "compiler" / "formal" / "main.exe")
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--corpus", action="store_true")
    ap.add_argument("--hint-free", action="store_true", help="the verified inference on the test programs without their hints")
    ap.add_argument("--reasons", action="store_true", help="with --corpus or --hint-free, why functions are outside the slice")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="programs of the corpus checked at a time")
    args = ap.parse_args()
    args.snakehead, args.formal = args.snakehead.resolve(), args.formal.resolve()
    if not args.formal.is_file():
        ap.error(f"{args.formal}: not built: dune build compiler/formal/main.exe")
    failed = 0
    files = sorted((ROOT / "tests" / "formal").glob("*.py"))
    for f in files:
        r = check(args.formal, f)
        got = "".join(line + "\n" for line in r.stdout.splitlines())
        expected = f.with_suffix(".txt")
        if args.update:
            expected.write_text(got, encoding="utf-8", newline="\n")
        elif died(r) or got != expected.read_text(encoding="utf-8"):
            print(f"FAIL {f.name}\n{r.stderr}{got}")
            failed += 1
        n = infer_check(args.formal, f)
        if died(n) or "DIFFERENT" in n.stdout:
            print(f"FAIL {f.name}: the verified inference and the compiler's types differ\n{n.stderr}{n.stdout}")
            failed += 1
        i = interp(args.formal, f)
        d = differs(i, args.python, f, args.snakehead) if i.returncode != 2 else None
        if d is not None:
            print(f"FAIL {f.name}: the verified interpreter and CPython differ\n{d}")
            failed += 1
    print(f"{len(files) - failed} of {len(files)} formal tests pass")
    failed += verified_infer(args.formal, args.update)
    failed += controls(args.formal)
    if args.corpus:
        corpus = sorted((ROOT / "tests" / "cases").glob("*.py")) + sorted((ROOT / "tests" / "expect").glob("*/*.py"))
        corpus += sorted((ROOT / "tests" / "ranges").rglob("*.py")) + sorted((ROOT / "tests" / "infer").glob("*.py")) + sorted((ROOT / "tests" / "corpus").glob("*.py"))
        n: Counter[str] = Counter()
        reasons: Counter[str] = Counter()
        with ThreadPoolExecutor(args.jobs) as pool:
            for c, why, out in pool.map(lambda f: corpus_program(args.snakehead, args.formal, args.python, f), corpus):
                n += c
                reasons += why
                print(out, end="")
        failed += n["failed"]
        for k, least in FLOOR.items():
            if n[k] < least:
                print(f"FAIL {k}: {n[k]}, under the floor of {least} (FLOOR)")
                failed += 1
        print(f"corpus: {len(corpus)} programs, {n['accepted']} functions accepted by the verified checker "
              f"({n['opaque']} of them with opaque parts), {n['rejected']} rejected, {n['outside']} outside the slice "
              f"({n['opaque_rejected']} of them rejected with their opaque parts, which may be what it cannot type), {n['not_programs']} files the compiler rejects alone, "
              f"{n['verified']} raise sets verified ({n['trusted_r']} given the compiler's for opaque parts, {n['raises_not']} not), "
              f"{n['frames']} frame placements verified ({n['trusted_f']} given the compiler's, {n['frames_not']} not), "
              f"{n['reused']} reuses of a frame object's storage in a loop verified ({n['reused_not']} not), "
              f"{n['level']} side-effect levels verified (and {n['level_given']} given the compiler's, {n['level_not']} not), "
              f"{n['noalloc']} functions verified to allocate nothing (and {n['noalloc_given']} given the compiler's, {n['noalloc_not']} not), {n['classes']} classes with no field read before it is set but those the compiler tests, "
              f"{n['owners']} functions that give integers back early or grow strs in place verified, "
              f"{n['once']} generic functions checked once for every type ({n['per_instance']} per instance), "
              f"the int ranges of {n['ranged']} functions verified ({n['range_locals']} locals with a range, {n['range_exprs']} expressions; {n['ranged_wrapping']} functions with --no-bigint), {n['runs']} programs run by the verified interpreter "
              f"({n['by_expect']} of them held to their `# expect:` line), {n['same']} functions typed the same by the verified "
              f"inference ({n['holes']} with something to infer, {n['whole']} of them with no part typed by the compiler), {n['left']} definitions with types left to the compiler's inference")
        print(f"tests/cases: {n['cases']} programs, {n['cases_whole']} with every function in the slice and every claim verified, "
              f"{n['cases_alone']} of them with none given the compiler's word for an opaque part, {n['cases_plain']} with no opaque part")
        if args.reasons:
            for why, k in reasons.most_common():
                print(f"{k:5} {why}")
    if args.hint_free:
        failed += hint_free(args.snakehead, args.formal, args.jobs, args.reasons)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
