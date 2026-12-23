"""The verified HIR on the compiler's HIR (formal/, compiler/lib/formal).

tests/formal/*.py against their *.txt, the expected `snakehead check --formal` output, and each
of them that `snakehead interp` runs against CPython (stdout and exit status). With --corpus,
also every program of tests/cases, tests/expect and tests/infer: none of its functions may be
rejected by the verified checker, none typed otherwise by the inference proved sound (its
unannotated locals, parameters and return types inferred again, --formal-infer), no compiler raise set may miss a class the verified analysis finds, no object
the compiler places in a frame may escape by the verified escape analysis, and each
program the verified interpreter runs must print what CPython prints. A tests/expect program where
Snakehead stops and CPython does not (SPEC.md 4.3's rows, 8.1's machine-dependent limits) is held
to its `# expect:` line instead, as tests/expect_test.py holds the compiled program: the
interpreter stops with that text (and not its `# expect-not:`), with the compiled program's
output and exit status (built with `snakehead build`).

Then `snakehead check --verified-infer` on each program of tests/infer, its note or its error
against tests/formal/verified_infer.txt; with --corpus, on every program, none may fail.

    python tests/formal_test.py [--update] [--corpus] [--snakehead PATH] [--python PATH]
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def check(snakehead: Path, f: Path) -> subprocess.CompletedProcess:
    return subprocess.run([str(snakehead), "check", "--no-ast-compare", "--formal", str(f)], capture_output=True, text=True)


def infer_check(snakehead: Path, f: Path) -> subprocess.CompletedProcess:
    """Inference proved sound in Rocq against the compiler's types (--formal-infer)."""
    return subprocess.run([str(snakehead), "check", "--no-ast-compare", "--formal-infer", str(f)], capture_output=True, text=True)


def inferred_counts(r: subprocess.CompletedProcess) -> tuple[int, int]:
    """(functions inferred the same, of them with holes to infer) of a --formal-infer run."""
    m = re.search(r"formal inference: (\d+) the same \((\d+) with holes inferred\)", r.stdout)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)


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


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--corpus", action="store_true")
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
        corpus += sorted((ROOT / "tests" / "infer").glob("*.py"))
        accepted = verified = frames = runs = trusted_r = trusted_f = by_expect = same = holes = left = 0
        for f in corpus:
            r = check(args.snakehead, f)
            accepted += r.stdout.count(": accepted")
            # an opaque part's verdicts: verified alone, or given the compiler's summaries of it
            given = "verified given the compiler's"
            trusted_r += r.stdout.count("raise set " + given)
            trusted_f += r.stdout.count("frame placement " + given)
            verified += r.stdout.count("raise set verified") - r.stdout.count("raise set " + given)
            frames += (r.stdout.count(": accepted") - r.stdout.count("FRAME OBJECT MAY ESCAPE") - r.stdout.count("placement not checked")
                       - r.stdout.count("frame placement not verified") - r.stdout.count("frame placement " + given))
            if "Fatal error: exception" in r.stderr or any(w in r.stdout for w in ("REJECTED", "RAISES", "FRAME")):
                print(f"FAIL {f.relative_to(ROOT)}\n{r.stderr}{r.stdout}")
                failed += 1
                continue
            if r.returncode != 0:  # a program the compiler rejects (run as a module of another)
                continue
            n = infer_check(args.snakehead, f)
            if "Fatal error: exception" in n.stderr or "DIFFERENT" in n.stdout:
                print(f"FAIL {f.relative_to(ROOT)}: the verified inference and the compiler's types differ\n{n.stderr}{n.stdout}")
                failed += 1
            # --verified-infer would stop where the verified inference finds no type (tests/infer's
            # are held to tests/formal/verified_infer.txt instead)
            elif ": not inferred" in n.stdout and f.parent != ROOT / "tests" / "infer":
                print(f"FAIL {f.relative_to(ROOT)}: the verified inference finds no type (--verified-infer stops)\n{n.stdout}")
                failed += 1
            # what the compiler's (unverified) inference still fills, outside the verified slice
            left += len(re.findall(r"^left to the compiler's inference", n.stdout, re.M))
            a, b = inferred_counts(n)
            same += a
            holes += b
            i = interp(args.snakehead, f)
            if i.returncode == 2:
                continue
            runs += 1
            how, d = oracle(i, args.python, f, args.snakehead)
            by_expect += how == "expect"
            if d is not None:
                print(f"FAIL {f.relative_to(ROOT)}: the verified interpreter and CPython differ\n{d}")
                failed += 1
        print(f"corpus: {len(corpus)} programs, {accepted} functions accepted by the verified checker, "
              f"{verified} raise sets verified (and {trusted_r} given the compiler's for opaque parts), "
              f"{frames} frame placements verified (and {trusted_f} given the compiler's), {runs} programs run by the verified interpreter "
              f"({by_expect} of them held to their `# expect:` line), {same} functions typed the same by the verified "
              f"inference ({holes} with something to infer), {left} definitions with types left to the compiler's inference")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
