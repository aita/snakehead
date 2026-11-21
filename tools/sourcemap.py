"""Write the Snakehead source map of generated C++ files.

    python tools/sourcemap.py OUT.snkmap FILE.cpp [FILE.hpp ...]

Each generated file names its Python source on a line `// Snakehead source:
NAME.py` and marks the Python line of the code that follows with `// L<n>:
<python source>` comments, either alone on a line (covering the lines below it
up to the next mark) or at the end of a line (from that line on). The compiler
will write the map itself; for step 0 this script reads the hand-written files.

The map is plain text, one record per line, so the runtime can read it without
a parser library and a person can read it too:

    snakehead-sourcemap 1
    file <C++ file name> <Python file name>
    <C++ line> <Python line> <Python source>

The records of a file are sorted by C++ line; a C++ line maps to the record with
the greatest C++ line not after it. The runtime looks for `<program>.snkmap`
beside the executable when it reports a fault.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

SOURCE = re.compile(r"//\s*Snakehead source:\s*(\S+)")
MARK = re.compile(r"//\s*L(\d+):\s?(.*)$")


def records(path: Path) -> tuple[str, list[tuple[int, int, str]]]:
    python_file = ""
    out: list[tuple[int, int, str]] = []
    for number, text in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        if not python_file and (m := SOURCE.search(text)):
            python_file = m.group(1)
            continue
        if m := MARK.search(text):
            out.append((number, int(m.group(1)), m.group(2).strip()))
    if not python_file:
        raise SystemExit(f"{path}: no '// Snakehead source: NAME.py' line")
    return python_file, out


def main(argv: list[str]) -> None:
    if len(argv) < 2:
        raise SystemExit(__doc__)
    lines = ["snakehead-sourcemap 1"]
    for name in argv[1:]:
        path = Path(name)
        python_file, recs = records(path)
        lines.append(f"file {path.name} {python_file}")
        lines += [f"{cpp} {py} {text}" for cpp, py, text in recs]
    Path(argv[0]).write_text("\n".join(lines) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main(sys.argv[1:])
