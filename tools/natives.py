# SPDX-License-Identifier: MIT
"""The register VM's natives (compiler/ocaml/src/vm/natives.def): sorts the file, and writes the port's table of them,
compiler/python/vm/vm_native_table.py. Run it after a change of natives.def or a merge; tests/selfhost_test.py checks that it was.

    python tools/natives.py            # rewrite both
    python tools/natives.py --check    # say whether they are as it writes them
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEF = ROOT / "compiler" / "ocaml" / "src" / "vm" / "natives.def"
TABLE = ROOT / "compiler" / "python" / "vm" / "vm_native_table.py"
HEAD = '''# SPDX-License-Identifier: MIT
"""The VM's natives, as compiler/ocaml/src/vm/natives.def has them: written by tools/natives.py, not by hand."""

# A call of a native that is not here is refused
KNOWN = {
'''
CALLS = '''}

# The runtime's functions that are one native, called with the arguments
CALLS = {
'''


def read(text: str) -> tuple[list[str], dict[str, list[str]]]:
    """The comment at the top; each native, with the C++ functions that are it."""
    lines = text.splitlines()
    natives: dict[str, list[str]] = {}
    of: dict[str, str] = {}
    for line in lines:
        if not line or line.startswith("#"):
            continue
        name, eq, functions = line.partition(" = ")
        if " " in name or (eq and not functions.split()):
            raise SystemExit(f"natives.def: {line!r} is neither NATIVE nor NATIVE = FUNCTION ...")
        # (a merge may leave the line of each side)
        known = natives.setdefault(name, [])
        for f in functions.split():
            if of.setdefault(f, name) != name:
                raise SystemExit(f"natives.def: {f} is both {of[f]} and {name}")
            if f not in known:
                known.append(f)
    return [line for line in lines if line.startswith("#")], natives


def written(text: str) -> tuple[str, str]:
    head, natives = read(text)
    names = sorted(natives)
    lines = [name + (" = " + " ".join(sorted(natives[name])) if natives[name] else "") for name in names]
    calls = sorted((f, name) for name in names for f in natives[name])
    table = HEAD + "".join(f'    "{n}": True,\n' for n in names if not n.startswith("sys:")) + CALLS + "".join(f'    "{f}": "{n}",\n' for f, n in calls) + "}\n"
    return "\n".join([*head, "", *lines]) + "\n", table


def main() -> int:
    texts = written(DEF.read_text(encoding="utf-8"))
    stale = [p for p, text in zip((DEF, TABLE), texts) if not p.exists() or p.read_text(encoding="utf-8") != text]
    if sys.argv[1:] == ["--check"]:
        for p in stale:
            print(f"FAIL {p.relative_to(ROOT).as_posix()} is not as tools/natives.py writes it: run python tools/natives.py")
        return 1 if stale else 0
    for p, text in zip((DEF, TABLE), texts):
        p.write_text(text, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
