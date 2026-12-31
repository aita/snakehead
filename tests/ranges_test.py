# SPDX-License-Identifier: MIT
"""The range rules: tests/ranges/*.py (and no_bigint/*.py, where an int wraps) against their *.txt, the
expected `snakehead check --report=ranges` output (each int local's range and each int expression's, or why it
has none; docs/design/integers.md section 2).

    python tests/ranges_test.py [--update] [--snakehead PATH]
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
    files = sorted((ROOT / "tests" / "ranges").rglob("*.py"))
    for f in files:
        r = subprocess.run([str(args.snakehead), "check", "-X", "no-ast-compare", "--report=ranges", str(f)], capture_output=True, text=True)
        got = "".join(line + "\n" for line in r.stdout.splitlines() if not line.endswith(": ok"))
        expected = f.with_suffix(".txt")
        if args.update:
            expected.write_text(got, encoding="utf-8", newline="\n")
        elif r.returncode != 0 or got != expected.read_text(encoding="utf-8"):
            print(f"FAIL {f.name}\n{r.stderr}{got}")
            failed += 1
    print(f"{len(files) - failed} of {len(files)} range reports equal")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
