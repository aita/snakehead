# SPDX-License-Identifier: MIT
"""Write compiler/ocaml/src/semantic/private_names.ml: the private methods of stdlib/'s classes that CPython's
classes of the same names have too.

    python tools/private_names.py           # rewrite the file
    python tools/private_names.py --check   # exit 1 when it is not what this writes

A program's class may override those (random.Random._randbelow); any other private method of stdlib/ is Snakehead's
own, and a program's method of its name is an error (semantic/decl.ml, over_private). Run with CPython 3.14 on Linux.
"""
from __future__ import annotations

import ast
import importlib
import sys
import textwrap
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STDLIB = ROOT / "stdlib"
OUT = ROOT / "compiler" / "ocaml" / "src" / "semantic" / "private_names.ml"

type Name = tuple[str, str]  # a module of stdlib/ and a name in it


class Library:
    """The classes of stdlib/, what they derive from and which names of its modules mean them."""

    def __init__(self) -> None:
        self.methods: dict[Name, set[str]] = {}
        self.bases: dict[Name, list[Name]] = {}
        self.means: dict[Name, Name] = {}  # what `from M import n [as x]` gives
        for p in sorted(STDLIB.rglob("*.py")):
            parts = p.relative_to(STDLIB).with_suffix("").parts
            package = parts[:-1]
            module = ".".join(package if parts[-1] == "__init__" else parts)
            for s in ast.walk(ast.parse(p.read_text(encoding="utf-8"))):
                if isinstance(s, ast.ImportFrom):
                    above = package[:len(package) - s.level + 1] if s.level else ()
                    source = ".".join([*above, *([s.module] if s.module else [])])
                    for a in s.names:
                        self.means[module, a.asname or a.name] = (source, a.name)
                elif isinstance(s, ast.ClassDef):
                    self.methods[module, s.name] = {m.name for m in s.body if isinstance(m, ast.FunctionDef | ast.AsyncFunctionDef)}
                    self.bases[module, s.name] = [self.named(module, b) for b in s.bases]

    @staticmethod
    def named(module: str, base: ast.expr) -> Name:
        if isinstance(base, ast.Subscript):
            base = base.value
        name = ast.unparse(base)
        at, _, last = name.rpartition(".")
        return (at or module, last)

    def cls(self, name: Name) -> Name | None:
        seen = set[Name]()
        while name not in self.methods and name in self.means and name not in seen:
            seen.add(name)
            name = self.means[name]
        return name if name in self.methods else None

    def private(self, name: Name) -> set[str]:
        """The private methods an object of the class has, its bases' among them."""
        got = {m for m in self.methods[name] if m.startswith("_") and not (m.startswith("__") and m.endswith("__"))}
        for b in self.bases[name]:
            if (c := self.cls(b)) is not None and c != name:
                got |= self.private(c)
        return got

    def above(self, name: Name) -> set[str]:
        """The private methods that both have in a class above."""
        got = set[str]()
        for b in self.bases[name]:
            if (c := self.cls(b)) is not None and c != name:
                got |= self.both(c) | self.above(c)
        return got

    def both(self, name: Name) -> set[str]:
        """The private methods of the class that CPython's has too."""
        theirs = self.cpython(name)
        return {m for m in self.private(name) if any(hasattr(c, m) for c in theirs)}

    def cpython(self, name: Name) -> list[type]:
        """CPython's classes the class stands for: of its own module's name, and of each module that imports it."""
        module, cname = name
        places = {(module.removeprefix("_dyn_"), cname)} | {n for n in self.means if self.cls(n) == name}
        found: list[type] = []
        for m, n in sorted(places):
            try:
                c = getattr(importlib.import_module(m), n, None)
            except ImportError:
                continue
            if isinstance(c, type):
                found.append(c)
        return found


def text() -> str:
    lib = Library()
    out = ["(* SPDX-License-Identifier: MIT *)",
           "(* The private methods of the standard library's classes that CPython 3.14's classes have too; a class below has them as well:\n"
           "   written by tools/private_names.py; do not edit. *)", "", "let names = ["]
    for name in sorted(lib.methods):
        if new := sorted(lib.both(name) - lib.above(name)):
            lines = textwrap.wrap(" ".join(new), 110, break_long_words=False)
            out.append(f'  (("{name[0]}", "{name[1]}"),\n   "' + " \\\n    ".join(lines) + '");')
    return "\n".join([*out, "]", ""])


def main() -> int:
    if sys.version_info[:2] != (3, 14) or sys.platform != "linux":
        sys.exit("run it with CPython 3.14 on Linux")
    new = text()
    if "--check" in sys.argv[1:]:
        if OUT.read_text(encoding="utf-8") == new:
            return 0
        print(f"{OUT.relative_to(ROOT)} is not what CPython has: run python tools/private_names.py")
        return 1
    OUT.write_text(new, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
