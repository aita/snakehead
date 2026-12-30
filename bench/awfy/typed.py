# SPDX-License-Identifier: MIT
"""The programs of are-we-fast-yet with type hints, as edits of the suite's files (typed.json).

An edit is [start, end, text]: the characters start to end of the file become the text. So the files
themselves are not here. An edited file keeps the licence of the file it was made from.

    python bench/awfy/typed.py show DIR    write the typed programs into DIR, one directory each
    python bench/awfy/typed.py make DIR    typed.json from the programs in DIR
"""
from __future__ import annotations

import difflib
import json
import re
import sys
from pathlib import Path

EDITS = Path(__file__).with_suffix(".json")


def programs() -> dict[str, dict[str, list[tuple[int, int, str]]]]:
    found: dict[str, dict[str, list[tuple[int, int, str]]]] = json.loads(EDITS.read_text(encoding="utf-8"))
    return found


def write(name: str, suite: Path, to: Path) -> None:
    """The typed files of a program, from the suite's Python directory."""
    edits = programs()[name]
    for path in suite.rglob("*.py"):
        text = path.read_text(encoding="utf-8")
        for start, end, new in reversed(edits.get(path.relative_to(suite).as_posix(), [])):
            text = text[:start] + new + text[end:]
        copy = to / path.relative_to(suite)
        copy.parent.mkdir(parents=True, exist_ok=True)
        copy.write_text(text, encoding="utf-8")


def edits_of(old: str, new: str) -> list[tuple[int, int, str]]:
    a, b = re.findall(r"\w+|\s+|.", old), re.findall(r"\w+|\s+|.", new)
    at = [0]
    for word in a:
        at.append(at[-1] + len(word))
    return [(at[i], at[j], "".join(b[k:m])) for op, i, j, k, m in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes() if op != "equal"]


def main() -> int:
    import measure
    if len(sys.argv) != 3 or sys.argv[1] not in ("show", "make"):
        sys.exit(__doc__)
    suite, where = measure.python_files(), Path(sys.argv[2])
    if sys.argv[1] == "show":
        for name in programs():
            write(name, suite, where / name)
        return 0
    made: dict[str, dict[str, list[tuple[int, int, str]]]] = {}
    for name in measure.PROGRAMS:
        if (where / name).is_dir():
            made[name] = {}
            for path in sorted((where / name).rglob("*.py")):
                file = path.relative_to(where / name).as_posix()
                edits = edits_of((suite / file).read_text(encoding="utf-8"), path.read_text(encoding="utf-8"))
                if edits:
                    made[name][file] = edits
    lines = [f' {json.dumps(n)}: {{\n' + ",\n".join(f"  {json.dumps(f)}: [\n   " + ",\n   ".join(json.dumps(e) for e in edits) + "]" for f, edits in files.items()) + "}"
             for n, files in made.items()]
    EDITS.write_text("{\n" + ",\n".join(lines) + "\n}\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
