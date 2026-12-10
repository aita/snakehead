"""The verified checker on the compiler's HIR (formal/, compiler/lib/formal): tests/formal/*.py
against their *.txt, the expected `snakehead check --formal` output; with --corpus, also every
program of tests/cases and tests/expect, none of whose functions the verified checker may reject.

    python tests/formal_test.py [--update] [--corpus] [--snakehead PATH]
"""
import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def run(snakehead: Path, f: Path) -> subprocess.CompletedProcess:
    return subprocess.run([str(snakehead), "check", "--no-ast-compare", "--formal", str(f)], capture_output=True, text=True)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--corpus", action="store_true")
    args = ap.parse_args()
    failed = 0
    files = sorted((ROOT / "tests" / "formal").glob("*.py"))
    for f in files:
        r = run(args.snakehead, f)
        got = "".join(line + "\n" for line in r.stdout.splitlines() if not line.endswith(": ok"))
        expected = f.with_suffix(".txt")
        if args.update:
            expected.write_text(got, encoding="utf-8", newline="\n")
        elif "Fatal error" in r.stderr or got != expected.read_text(encoding="utf-8"):
            print(f"FAIL {f.name}\n{r.stderr}{got}")
            failed += 1
    print(f"{len(files) - failed} of {len(files)} formal reports equal")
    if args.corpus:
        corpus = sorted((ROOT / "tests" / "cases").glob("*.py")) + sorted((ROOT / "tests" / "expect").glob("*/*.py"))
        accepted = 0
        for f in corpus:
            r = run(args.snakehead, f)
            accepted += r.stdout.count(": accepted\n")
            if "Fatal error" in r.stderr or "REJECTED" in r.stdout:
                print(f"FAIL {f.relative_to(ROOT)}\n{r.stderr}{r.stdout}")
                failed += 1
        print(f"corpus: {len(corpus)} programs, {accepted} functions accepted by the verified checker")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
