# SPDX-License-Identifier: MIT
"""Rejects (specification 8): each file in tests/rejects starts with

    # error: LINE:COL: text

(or `# error: text` for an error of the whole file, which has no place) and both
`snakehead check` and `snakehead cpp` must fail with an error at that line and column whose
message contains the text. Every restriction is decided before the lowering, which check
does not run: cpp, which lowers what check accepted, must reject the same way.

A reject with a line starting `# cpython: SyntaxWarning` is one of the constructs CPython 3.14 warns of
when it compiles them, which Snakehead always rejects (SPEC.md 7.1): when the
Python running this test is 3.14 or later, compiling the file must give a SyntaxWarning there
too, so that the list stays CPython's.

One whose second line starts `# snakehead: --no-bigint` is compiled with that option.

    python tests/rejects_test.py [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
import warnings
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def cpython_warns(source: str, name: str) -> bool:
    """Whether CPython compiling [source] warns with a SyntaxWarning."""
    with warnings.catch_warnings(record=True) as caught:
        warnings.simplefilter("always")
        try:
            compile(source, name, "exec")
        except SyntaxError:
            return False
    return any(issubclass(w.category, SyntaxWarning) for w in caught)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    failed = 0
    # rejects/*/ hold rejects that need a project (a host API's stub in their snakehead.build)
    files = sorted((ROOT / "tests" / "rejects").glob("*.py")) + sorted((ROOT / "tests" / "rejects").glob("*/*.py"))
    with tempfile.TemporaryDirectory() as tmp:
        for f in files:
            source = f.read_text(encoding="utf-8")
            first = source.splitlines()[0]
            if any(l.startswith("# cpython: SyntaxWarning") for l in source.splitlines()[1:]) and sys.version_info >= (3, 14) and not cpython_warns(source, f.name):
                print(f"FAIL {f.name}: marked `# cpython: SyntaxWarning`, but CPython {sys.version.split()[0]} compiles it without one")
                failed += 1
                continue
            m = re.match(r"# error: (?:(\d+):(\d+): )?(.*)", first)
            if not m:
                print(f"FAIL {f.name}: no `# error: LINE:COL: text` line")
                failed += 1
                continue
            line, col, text = m.group(1), m.group(2), m.group(3)
            where = f"{line}:{col}: " if line else ""
            extra = ["--no-bigint"] if any(l.startswith("# snakehead: --no-bigint") for l in source.splitlines()[1:2]) else []
            for argv in (["check", "--no-ast-compare", *extra, str(f)], ["cpp", *extra, str(f), "-o", tmp]):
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
