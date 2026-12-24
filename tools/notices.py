# SPDX-License-Identifier: MIT
"""The copies of runtime/THIRD-PARTY-NOTICES.txt, the notices of the runtime and the standard modules.

    python tools/notices.py            # writes them
    python tools/notices.py --check    # fails if one is not the text's (tests/notices_test.py runs it)

The text is edited by hand. Its copies are runtime/src/notices.cpp, which a program's third_party_notices()
gives, and cpython-compat/snakehead/THIRD-PARTY-NOTICES.txt, the same function's under CPython.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TEXT = ROOT / "runtime" / "THIRD-PARTY-NOTICES.txt"
SOURCE = ROOT / "runtime" / "src" / "notices.cpp"
COPY = ROOT / "cpython-compat" / "snakehead" / "THIRD-PARTY-NOTICES.txt"
PIECE = 12000  # bytes of a string literal: MSVC takes 16,380 (C2026)
OPEN, CLOSE = 'R"notice(', ')notice"'


def read(path: Path) -> str:
    return path.read_bytes().decode("utf-8").replace("\r\n", "\n")


def pieces(text: str) -> list[str]:
    """The text in pieces of whole lines, each a string literal's."""
    if CLOSE in text:
        sys.exit(f"{TEXT}: it holds {CLOSE}, which ends a literal of notices.cpp")
    out = [""]
    for line in text.splitlines(keepends=True):
        if out[-1] and len((out[-1] + line).encode()) > PIECE:
            out.append("")
        out[-1] += line
    if any(len(p.encode()) > PIECE for p in out):
        sys.exit(f"{TEXT}: a line is longer than {PIECE} bytes")
    return out


def source(text: str) -> str:
    """notices.cpp with the text's literals in place of its own; the code around them stays."""
    old = read(SOURCE)
    begin, end = old.index(OPEN), old.rindex(CLOSE) + len(CLOSE)
    return old[:begin] + ",\n".join(OPEN + p + CLOSE for p in pieces(text)) + old[end:]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--check", action="store_true", help="compare with the files instead of writing them")
    args = ap.parse_args()
    text = read(TEXT)
    stale = 0
    for path, wanted in ((SOURCE, source(text)), (COPY, text)):
        if path.exists() and read(path) == wanted:
            continue
        if args.check:
            print(f"stale: {path.relative_to(ROOT)} (run tools/notices.py)")
            stale += 1
        else:
            path.write_text(wanted, encoding="utf-8", newline="\n")
            print(f"wrote {path.relative_to(ROOT)}")
    return 1 if stale else 0


if __name__ == "__main__":
    sys.exit(main())
