"""Rejects (specification 8): each file in tests/rejects starts with

    # error: LINE:COL: text

and `snakehead check` must fail with an error at that line and column whose message
contains the text.

    python tests/rejects_test.py [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "bin" / "main.exe")
    args = ap.parse_args()
    failed = 0
    # rejects/*/ hold rejects that need a project (a host API's stub in their snakehead.build)
    files = sorted((ROOT / "tests" / "rejects").glob("*.py")) + sorted((ROOT / "tests" / "rejects").glob("*/*.py"))
    for f in files:
        first = f.read_text(encoding="utf-8").splitlines()[0]
        m = re.match(r"# error: (\d+):(\d+): (.*)", first)
        if not m:
            print(f"FAIL {f.name}: no `# error: LINE:COL: text` line")
            failed += 1
            continue
        line, col, text = m.group(1), m.group(2), m.group(3)
        r = subprocess.run([str(args.snakehead), "check", "--no-ast-compare", str(f)], capture_output=True, text=True)
        expected = f":{line}:{col}: error: "
        if r.returncode == 0 or expected not in r.stderr or text not in r.stderr:
            print(f"FAIL {f.name}: expected {line}:{col}: {text}\n  got: {(r.stderr or r.stdout).strip()}")
            failed += 1
    print(f"{len(files) - failed} of {len(files)} rejects as expected")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
