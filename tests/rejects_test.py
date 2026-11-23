"""Rejects (specification 8): each file in tests/rejects starts with

    # error: LINE:COL: text

(or `# error: text` for an error of the whole file, which has no place) and both
`snakehead check` and `snakehead cpp` must fail with an error at that line and column whose
message contains the text. Every restriction is decided before the lowering, which check
does not run: cpp, which lowers what check accepted, must reject the same way.

    python tests/rejects_test.py [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "bin" / "main.exe")
    args = ap.parse_args()
    failed = 0
    # rejects/*/ hold rejects that need a project (a host API's stub in their snakehead.build)
    files = sorted((ROOT / "tests" / "rejects").glob("*.py")) + sorted((ROOT / "tests" / "rejects").glob("*/*.py"))
    with tempfile.TemporaryDirectory() as tmp:
        for f in files:
            first = f.read_text(encoding="utf-8").splitlines()[0]
            m = re.match(r"# error: (?:(\d+):(\d+): )?(.*)", first)
            if not m:
                print(f"FAIL {f.name}: no `# error: LINE:COL: text` line")
                failed += 1
                continue
            line, col, text = m.group(1), m.group(2), m.group(3)
            where = f"{line}:{col}: " if line else ""
            for argv in (["check", "--no-ast-compare", str(f)], ["cpp", str(f), "-o", tmp]):
                r = subprocess.run([str(args.snakehead), *argv], capture_output=True, text=True)
                if line:
                    placed = f":{line}:{col}: error: " in r.stderr
                else:
                    placed = re.search(r"\.py: error: ", r.stderr) is not None
                if r.returncode == 0 or not placed or text not in r.stderr:
                    print(f"FAIL {f.name} (snakehead {argv[0]}): expected {where}{text}\n  got: {(r.stderr or r.stdout).strip()}")
                    failed += 1
                    break
    print(f"{len(files) - failed} of {len(files)} rejects as expected (check and cpp)")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
