# SPDX-License-Identifier: MIT
"""The verified HIR on the compiler's HIR (formal/, compiler/lib/formal).

tests/formal/*.py against their *.txt, the expected `snakehead check --formal` output, and each
of them that `snakehead interp` runs against CPython (stdout and exit status). With --corpus,
also every program of tests/cases, tests/expect, tests/infer and tests/corpus (the last not run): none of its functions may be
rejected by the verified checker, none typed otherwise by the inference proved sound (its
unannotated locals, parameters and return types inferred again, --formal-infer), no compiler raise set may miss a class the verified analysis finds, no object
the compiler places in a frame may escape by the verified escape analysis, or be read after a
loop reuses its storage, none may change an object, print or allocate where the compiler says it
does not, no class may leave a field unset that the compiler reads without a test, no integer may
be given back early, nor a str grow in place, while something else holds it, and each
program the verified interpreter runs must print what CPython prints. A tests/expect program where
Snakehead stops and CPython does not (SPEC.md 4.3's rows, 8.1's machine-dependent limits) is held
to its `# expect:` line instead, as tests/expect_test.py holds the compiled program: the
interpreter stops with that text (and not its `# expect-not:`), with the compiled program's
output and exit status (built with `snakehead build`).

Then `snakehead check --verified-infer` on each program of tests/infer, its note or its error
against tests/formal/verified_infer.txt; with --corpus, on every program, none may fail.

--hint-free runs the verified inference on the programs with their hints taken out, which is
where it has most to infer: no function may be typed otherwise than by the compiler.

    python tests/formal_test.py [--update] [--corpus] [--hint-free] [--reasons] [--jobs N] [--snakehead PATH] [--python PATH]
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def check(snakehead: Path, f: Path) -> subprocess.CompletedProcess:
    return subprocess.run([str(snakehead), "check", "--no-ast-compare", "--formal", str(f)], capture_output=True, text=True)


def infer_check(snakehead: Path, f: Path) -> subprocess.CompletedProcess:
    """Inference proved sound in Rocq against the compiler's types (--formal-infer)."""
    return subprocess.run([str(snakehead), "check", "--no-ast-compare", "--formal-infer", str(f)], capture_output=True, text=True)


def inferred_counts(r: subprocess.CompletedProcess) -> tuple[int, int, int]:
    """(functions inferred the same, of them with holes to infer, of those with no part typed by
    the compiler) of a --formal-infer run."""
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


def interp(snakehead: Path, f: Path) -> subprocess.CompletedProcess:
    """snakehead interp's run of f. A program the interpreter does not run alone that calls a
    host's C++ (a stub beside it) runs replaying the host: the compiled program, built with
    --host-trace, writes what crosses the host boundary, and the interpreter takes the host's
    part from it (its run then carries the compiled program's output and exit status)."""
    r = subprocess.run([str(snakehead), "interp", str(f)], capture_output=True, text=True, timeout=120,
                       env={**os.environ, **program_env(f)}, encoding="utf-8", errors="replace")
    if r.returncode == 2 and any(f.parent.glob("*.snkstub")):
        return replayed(snakehead, f) or r
    return r


def replayed(snakehead: Path, f: Path) -> subprocess.CompletedProcess | None:
    env = {**os.environ, **program_env(f)}
    with tempfile.TemporaryDirectory() as out:
        b = subprocess.run([str(snakehead), "build", str(f), "--modules", "--host-trace", "-o", out],
                           capture_output=True, text=True, timeout=600, cwd=f.parent)
        if b.returncode != 0:
            return None
        exe = b.stdout.strip().splitlines()[-1]
        trace = str(Path(out) / "host.trace")
        c = subprocess.run([exe], capture_output=True, text=True, timeout=120, cwd=f.parent,
                           env={**env, "SNAKEHEAD_HOST_TRACE": trace}, encoding="utf-8", errors="replace")
        r = subprocess.run([str(snakehead), "interp", str(f)], capture_output=True, text=True, timeout=120,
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
    if "Fatal error: exception" in r.stderr:
        return ("", r.stderr)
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


def verified_infer(snakehead: Path, update: bool) -> int:
    """`snakehead check --verified-infer` on the programs of tests/infer (written without hints):
    its note against tests/formal/verified_infer.txt; none may stop."""
    got = ""
    for f in sorted((ROOT / "tests" / "infer").glob("*.py")):
        r = subprocess.run([str(snakehead), "check", "--no-ast-compare", "--verified-infer", str(f.relative_to(ROOT))],
                           capture_output=True, text=True, cwd=ROOT)
        lines = [l for l in r.stderr.splitlines() if ": error: " in l or l.startswith("note: verified inference")]
        got += f"{f.name}: exit {r.returncode}\n" + "".join("  " + l.replace("\\", "/") + "\n" for l in lines)
    expected = ROOT / "tests" / "formal" / "verified_infer.txt"
    # every program of tests/infer is typed (even with --update, which must not take a stop in)
    if ": exit 1" in got:
        print(f"FAIL --verified-infer stops on a program of tests/infer\n{got}")
        return 1
    if update:
        expected.write_text(got, encoding="utf-8", newline="\n")
        return 0
    if got != expected.read_text(encoding="utf-8"):
        print(f"FAIL --verified-infer on tests/infer\n{got}")
        return 1
    print("--verified-infer on tests/infer as expected")
    return 0


def corpus_program(snakehead: Path, python: str, f: Path) -> tuple[Counter[str], Counter[str], str]:
    """The gate on one program: its counts ("failed" among them), why its functions are outside the
    slice, and what to print."""
    n: Counter[str] = Counter()
    why: Counter[str] = Counter()
    out = ""
    r = check(snakehead, f)
    # an opaque part's verdicts: verified alone, or given the compiler's summaries of it
    given = "verified given the compiler's"
    n["accepted"] = r.stdout.count(": accepted")
    n["opaque"] = len(re.findall(r": accepted with \d+ opaque part", r.stdout))
    n["rejected"] = r.stdout.count(": REJECTED")
    for m in re.finditer(r": outside the slice \((.*)\)$", r.stdout, re.M):
        n["outside"] += 1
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
    n["trusted_f"] = r.stdout.count("frame placement " + given)
    n["verified"] = r.stdout.count("raise set verified") - r.stdout.count("raise set " + given)
    n["frames"] = (r.stdout.count(": accepted") - r.stdout.count("FRAME OBJECT MAY ESCAPE")
                   - r.stdout.count("frame placement not verified") - r.stdout.count("frame placement " + given))
    if "Fatal error: exception" in r.stderr or any(w in r.stdout for w in ("REJECTED", "RAISES", "FRAME", "A FIELD MAY", "AN OBJECT MAY", "beyond the compiler's word")):
        n["failed"] += 1
        return n, why, f"FAIL {f.relative_to(ROOT)}\n{r.stderr}{r.stdout}"
    if r.returncode != 0:  # a program the compiler rejects (run as a module of another)
        return n, why, out
    i = infer_check(snakehead, f)
    if "Fatal error: exception" in i.stderr or "DIFFERENT" in i.stdout:
        out += f"FAIL {f.relative_to(ROOT)}: the verified inference and the compiler's types differ\n{i.stderr}{i.stdout}"
        n["failed"] += 1
    # --verified-infer would stop where the verified inference finds no type (tests/infer's
    # are held to tests/formal/verified_infer.txt instead)
    elif ": not inferred" in i.stdout and f.parent != ROOT / "tests" / "infer":
        out += f"FAIL {f.relative_to(ROOT)}: the verified inference finds no type (--verified-infer stops)\n{i.stdout}"
        n["failed"] += 1
    # what the compiler's (unverified) inference still fills, outside the verified slice
    n["left"] = len(re.findall(r"^left to the compiler's inference", i.stdout, re.M))
    n["same"], n["holes"], n["whole"] = inferred_counts(i)
    if f.parent == ROOT / "tests" / "corpus":  # demos: checked and typed, not run (they are long)
        return n, why, out
    i = interp(snakehead, f)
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


def hint_free(snakehead: Path, jobs: int, reasons: bool) -> int:
    """--formal-infer on the test programs with their hints taken out (as tests/infer_roundtrip_test.py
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
            return f, subprocess.run([str(snakehead), "check", "--no-ast-compare", "--formal-infer", out.name],
                                     capture_output=True, text=True, cwd=out.parent).stdout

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
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--corpus", action="store_true")
    ap.add_argument("--hint-free", action="store_true", help="the verified inference on the test programs without their hints")
    ap.add_argument("--reasons", action="store_true", help="with --corpus or --hint-free, why functions are outside the slice")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="programs of the corpus checked at a time")
    args = ap.parse_args()
    failed = 0
    files = sorted((ROOT / "tests" / "formal").glob("*.py"))
    for f in files:
        r = check(args.snakehead, f)
        got = "".join(line + "\n" for line in r.stdout.splitlines() if not line.endswith(": ok"))
        expected = f.with_suffix(".txt")
        if args.update:
            expected.write_text(got, encoding="utf-8", newline="\n")
        elif "Fatal error: exception" in r.stderr or got != expected.read_text(encoding="utf-8"):
            print(f"FAIL {f.name}\n{r.stderr}{got}")
            failed += 1
        n = infer_check(args.snakehead, f)
        if "Fatal error: exception" in n.stderr or "DIFFERENT" in n.stdout:
            print(f"FAIL {f.name}: the verified inference and the compiler's types differ\n{n.stderr}{n.stdout}")
            failed += 1
        i = interp(args.snakehead, f)
        d = differs(i, args.python, f, args.snakehead) if i.returncode != 2 else None
        if d is not None:
            print(f"FAIL {f.name}: the verified interpreter and CPython differ\n{d}")
            failed += 1
    print(f"{len(files) - failed} of {len(files)} formal tests pass")
    failed += verified_infer(args.snakehead, args.update)
    if args.corpus:
        corpus = sorted((ROOT / "tests" / "cases").glob("*.py")) + sorted((ROOT / "tests" / "expect").glob("*/*.py"))
        corpus += sorted((ROOT / "tests" / "infer").glob("*.py")) + sorted((ROOT / "tests" / "corpus").glob("*.py"))
        n: Counter[str] = Counter()
        reasons: Counter[str] = Counter()
        with ThreadPoolExecutor(args.jobs) as pool:
            for c, why, out in pool.map(lambda f: corpus_program(args.snakehead, args.python, f), corpus):
                n += c
                reasons += why
                print(out, end="")
        failed += n["failed"]
        print(f"corpus: {len(corpus)} programs, {n['accepted']} functions accepted by the verified checker "
              f"({n['opaque']} of them with opaque parts), {n['rejected']} rejected, {n['outside']} outside the slice, "
              f"{n['verified']} raise sets verified (and {n['trusted_r']} given the compiler's for opaque parts), "
              f"{n['frames']} frame placements verified (and {n['trusted_f']} given the compiler's), "
              f"{n['reused']} reuses of a frame object's storage in a loop verified ({n['reused_not']} not), "
              f"{n['level']} side-effect levels verified (and {n['level_given']} given the compiler's, {n['level_not']} not), "
              f"{n['noalloc']} functions verified to allocate nothing (and {n['noalloc_given']} given the compiler's, {n['noalloc_not']} not), {n['classes']} classes with no field read before it is set but those the compiler tests, "
              f"{n['owners']} functions that give integers back early or grow strs in place verified, {n['runs']} programs run by the verified interpreter "
              f"({n['by_expect']} of them held to their `# expect:` line), {n['same']} functions typed the same by the verified "
              f"inference ({n['holes']} with something to infer, {n['whole']} of them with no part typed by the compiler), {n['left']} definitions with types left to the compiler's inference")
        if args.reasons:
            for why, k in reasons.most_common():
                print(f"{k:5} {why}")
    if args.hint_free:
        failed += hint_free(args.snakehead.resolve(), args.jobs, args.reasons)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
