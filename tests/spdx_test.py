# SPDX-License-Identifier: MIT
"""Every source file of Snakehead's own starts with an SPDX licence line.

The line is the file's first, or its second after a `#!` line:
`# SPDX-License-Identifier: MIT` in Python and shell, `// ...` in C and C++, `(* ... *)` in
OCaml and Rocq. Snakehead's own code is MIT (LICENSE). A file adapted from CPython, as
runtime/THIRD-PARTY-NOTICES.txt and formal/THIRD-PARTY-NOTICES.txt list them, is `MIT AND PSF-2.0`; the Unicode tables are
`MIT AND Unicode-3.0`; the binary-trees benchmark, after the Benchmarks Game's program, is
`MIT AND BSD-3-Clause`; a C library's licence that a program with the library in it carries
(runtime/native/*_notice.inc) is that licence's own.

Test inputs and expected outputs (tests/cases, tests/golden and the like) carry no line: a
line there would move every position the tests check. tools/bench_drafts/langs keeps its own
licence files, and runtime/native/hacl is a library's sources as they are, each with its licence.

    python tests/spdx_test.py          # check
    python tests/spdx_test.py --fix    # add or correct the lines
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NOTICES = (ROOT / "runtime" / "THIRD-PARTY-NOTICES.txt", ROOT / "formal" / "THIRD-PARTY-NOTICES.txt")

# what is covered: these trees, and the test drivers themselves (tests/ and tests/parser/
# only, not the directories of inputs below them)
TREES = ("backend", "bench", "compiler", "cpython-compat", "demos", "formal", "runtime", "stdlib", "tools")
DRIVERS = (":(glob)tests/*.py", ":(glob)tests/parser/*.py")
SKIP = ("tools/bench_drafts/", "runtime/native/hacl/", "compiler/python/base/hostio.pyi")  # (the last: as `snakehead stubgen` writes it)

COMMENT = {
    ".py": ("# ", ""), ".pyi": ("# ", ""), ".sh": ("# ", ""),
    ".c": ("// ", ""), ".h": ("// ", ""), ".cpp": ("// ", ""), ".hpp": ("// ", ""),
    ".cppm": ("// ", ""), ".inc": ("// ", ""),
    ".glsl": ("// ", ""), ".vert": ("// ", ""), ".frag": ("// ", ""), ".comp": ("// ", ""),
    ".ml": ("(* ", " *)"), ".mli": ("(* ", " *)"), ".mly": ("(* ", " *)"), ".mll": ("(* ", " *)"),
    ".v": ("(* ", " *)"),
}

OTHER = {
    "compiler/ocaml/src/term/width_data.ml": "MIT AND Unicode-3.0",
    "runtime/include/snakehead/core/unicode.hpp": "MIT AND Unicode-3.0",
    "runtime/src/core_unicode.cpp": "MIT AND Unicode-3.0",
    "stdlib/snakehead_unicode_data.py": "MIT AND Unicode-3.0",
    "stdlib/snakehead_unicode_names.py": "MIT AND Unicode-3.0",
    "runtime/src/core_number.cpp": "MIT AND PSF-2.0 AND BSL-1.0",   # (and MIT is fast_float's too)
    "compiler/ocaml/src/formal/unicode_tables.ml": "MIT AND Unicode-3.0",
    "bench/bintrees_gc/bintrees.py": "MIT AND BSD-3-Clause",
    "runtime/native/zlib_notice.inc": "Zlib",
    "runtime/native/sqlite3_notice.inc": "blessing",
    "runtime/native/bz2_notice.inc": "bzip2-1.0.6",
    "runtime/native/lzma_notice.inc": "0BSD",
    "runtime/native/zstd_notice.inc": "BSD-3-Clause AND MIT",
    "runtime/native/ssl_notice.inc": "Apache-2.0",
}

LINE = re.compile(r"SPDX-License-Identifier: (.+?)(?: \*\))?$")


def from_cpython() -> set[str]:
    """The files the notices name as adapted from CPython, or from code it carries."""
    out: set[str] = set()
    for notices in NOTICES:
        found = re.findall(r"^- snakehead/(\S+?):", notices.read_text(encoding="utf-8"), re.M)
        if not found:
            sys.exit(f"{notices}: no adapted files listed")
        out |= set(found)
    return out


def covered() -> list[str]:
    out = subprocess.run(["git", "ls-files", *TREES, *DRIVERS], cwd=ROOT, capture_output=True,
                         text=True, check=True).stdout.split()
    return sorted(p for p in out if Path(p).suffix in COMMENT and not p.startswith(SKIP))


def expected(path: str, cpython: set[str]) -> str:
    if path in OTHER:
        return OTHER[path]
    return "MIT AND PSF-2.0" if path in cpython else "MIT"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--fix", action="store_true")
    args = ap.parse_args()
    cpython = from_cpython()
    files = covered()
    for p in sorted(cpython | set(OTHER)):
        if p not in files:
            print(f"FAIL {p}: named for a licence, but not a covered source file")
            return 1
    bad = 0
    for p in files:
        path = ROOT / p
        lines = path.read_text(encoding="utf-8").split("\n")
        at = 1 if lines[0].startswith("#!") else 0
        before, after = COMMENT[path.suffix]
        want = f"{before}SPDX-License-Identifier: {expected(p, cpython)}{after}"
        m = LINE.search(lines[at]) if at < len(lines) else None
        if at < len(lines) and lines[at] == want:
            continue
        if args.fix:
            if m:
                lines[at] = want
            else:
                lines.insert(at, want)
            path.write_bytes("\n".join(lines).encode("utf-8"))
            continue
        bad += 1
        got = m.group(1) if m else "no SPDX line"
        print(f"FAIL {p}:{at + 1}: {got}, expected {want!r}")
    print(f"{len(files) - bad} of {len(files)} source files with the expected SPDX line")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
