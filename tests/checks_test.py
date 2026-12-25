# SPDX-License-Identifier: MIT
"""The range proofs: tests/checks/*.py against their *.txt, the
expected `snakehead check --checks` output (each list index that keeps its bounds check, and why).

    python tests/checks_test.py [--update] [--snakehead PATH]
"""
import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true")
    args = ap.parse_args()
    failed = 0
    files = sorted((ROOT / "tests" / "checks").glob("*.py"))
    for f in files:
        r = subprocess.run([str(args.snakehead), "check", "--no-ast-compare", "--checks", str(f)], capture_output=True, text=True)
        got = "".join(line + "\n" for line in r.stdout.splitlines() if not line.endswith(": ok"))
        expected = f.with_suffix(".txt")
        if args.update:
            expected.write_text(got, encoding="utf-8", newline="\n")
        elif r.returncode != 0 or got != expected.read_text(encoding="utf-8"):
            print(f"FAIL {f.name}\n{r.stderr}{got}")
            failed += 1
    print(f"{len(files) - failed} of {len(files)} check reports equal")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
