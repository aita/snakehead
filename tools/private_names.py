# SPDX-License-Identifier: MIT
"""Write compiler/ocaml/src/semantic/private_names.ml and its port compiler/python/hir/private_names.py: the private methods and fields of stdlib/'s classes that CPython's
classes of the same names have not.

    python tools/private_names.py           # rewrite the files
    python tools/private_names.py --check   # exit 1 when they are not what this writes

Those are Snakehead's own: a member of such a name in a program's class is another one (syntax/own_member.ml). One that CPython's
class has too (random.Random._randbelow) is replaced by the program's as there. A dynamic module of stdlib/ finds its members by
their text when it runs, so there one of our own has a name that no program has by accident, _snk_x: any other is refused here.
Run with CPython 3.14 on Linux.
"""
from __future__ import annotations

import ast
import importlib
import inspect
import re
import sys
import textwrap
from collections.abc import Iterator
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STDLIB = ROOT / "stdlib"
OUT = ROOT / "compiler" / "ocaml" / "src" / "semantic" / "private_names.ml"
PORT = ROOT / "compiler" / "python" / "hir" / "private_names.py"

type Name = tuple[str, str]  # a module of stdlib/ and a name in it


def is_private(n: str) -> bool:
    """_x; not __x, which has its class's name in it, nor an Enum's _x_."""
    return n.startswith("_") and not n.startswith("__") and not n.endswith("_")


def methods_of(c: ast.ClassDef) -> set[str]:
    return {m.name for m in c.body if isinstance(m, ast.FunctionDef | ast.AsyncFunctionDef)}


def targets(t: ast.expr) -> Iterator[ast.expr]:
    match t:
        case ast.Tuple(elts=es) | ast.List(elts=es):
            for e in es:
                yield from targets(e)
        case ast.Starred(value=e):
            yield from targets(e)
        case _:
            yield t


def fields_of(c: ast.ClassDef) -> set[str]:
    """What the class's body gives a value or a type, and what its methods store in their first parameter."""
    got = set[str]()
    for s in c.body:
        if isinstance(s, ast.Assign | ast.AnnAssign):
            for t in s.targets if isinstance(s, ast.Assign) else [s.target]:
                got |= {x.id for x in targets(t) if isinstance(x, ast.Name)}
            if s.value is not None and "__slots__" in got:
                got |= {x.value for x in ast.walk(s.value) if isinstance(x, ast.Constant) and isinstance(x.value, str)}
        elif isinstance(s, ast.FunctionDef | ast.AsyncFunctionDef) and (ps := s.args.posonlyargs + s.args.args):
            got |= {x.attr for x in ast.walk(s) if isinstance(x, ast.Attribute) and isinstance(x.ctx, ast.Store)
                    and isinstance(x.value, ast.Name) and x.value.id == ps[0].arg}
    return got


class Library:
    """The classes of stdlib/, what they derive from and which names of its modules mean them."""

    def __init__(self) -> None:
        self.classes: dict[Name, ast.ClassDef] = {}
        self.bases: dict[Name, list[Name]] = {}
        self.means: dict[Name, Name] = {}  # what `from M import n [as x]` gives
        self.dynamic = set[str]()  # the modules of dynamic code
        for p in sorted(STDLIB.rglob("*.py")):
            parts = p.relative_to(STDLIB).with_suffix("").parts
            package = parts[:-1]
            module = ".".join(package if parts[-1] == "__init__" else parts)
            source_text = p.read_text(encoding="utf-8")
            if "\n# snakehead: mode=python" in source_text:
                self.dynamic.add(module)
            for s in ast.walk(ast.parse(source_text)):
                if isinstance(s, ast.ImportFrom):
                    above = package[:len(package) - s.level + 1] if s.level else ()
                    source = ".".join([*above, *([s.module] if s.module else [])])
                    for a in s.names:
                        self.means[module, a.asname or a.name] = (source, a.name)
                elif isinstance(s, ast.ClassDef):
                    self.classes[module, s.name] = s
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
        while name not in self.classes and name in self.means and name not in seen:
            seen.add(name)
            name = self.means[name]
        return name if name in self.classes else None

    def private(self, name: Name) -> tuple[set[str], set[str]]:
        """The private methods and fields an object of the class has, its bases' among them."""
        methods = {m for m in methods_of(self.classes[name]) if is_private(m)}
        fields = {f for f in fields_of(self.classes[name]) if is_private(f)}
        for b in self.bases[name]:
            if (c := self.cls(b)) is not None and c != name:
                ms, fs = self.private(c)
                methods |= ms
                fields |= fs
        return methods, fields - methods

    def cpython(self, name: Name) -> list[type]:
        """CPython's classes the class stands for: of its own module's name, and of each module that imports it."""
        module, cname = name
        if given := re.fullmatch(r"_snk_class_(\w+)_(?:str|bytes)", cname):  # (Popen[str])
            return self.cpython((module, given[1]))
        places = {(module.removeprefix("_dyn_"), cname), (module.removeprefix("_"), cname)} | {n for n in self.means if self.cls(n) == name}
        if module == "_http_tls":  # (syntax/network_names.ml)
            places |= {("http.client", cname), ("http.server", cname)}
        found: list[type] = []
        for m, n in sorted(places):
            try:
                c = getattr(importlib.import_module(m), n, None)
            except ImportError:
                continue
            if isinstance(c, type):
                found.append(c)
        return found


def names_of(c: type) -> set[str]:
    """The attributes that CPython's class and its objects have."""
    got = set(dir(c))
    for k in c.__mro__:
        try:
            tree = ast.parse(textwrap.dedent(inspect.getsource(k))).body[0]
        except (OSError, TypeError, SyntaxError, IndexError):  # (written in C)
            continue
        if isinstance(tree, ast.ClassDef) and tree.name == k.__name__:
            got |= fields_of(tree)
    return got


def theirs_of(lib: Library, name: Name) -> set[str]:
    """What CPython's classes of the name have; of a class that CPython has not (CompressedFile), what its classes below have there:
    LZMAFile's _fp is a name of CPython's, wherever we keep it."""
    if found := lib.cpython(name):
        return set[str]().union(*map(names_of, found))
    below = [c for c, bases in lib.bases.items() if c != name and any(lib.cls(b) == name for b in bases)]
    return set[str]().union(*(theirs_of(lib, c) for c in below))


def found_by_text(lib: Library) -> list[str]:
    """What the classes of dynamic modules define or read of themselves by a private name of our own that is not _snk_x."""
    found: list[str] = []
    for name in sorted(lib.classes):
        if name[0] in lib.dynamic:
            c = lib.classes[name]
            used = methods_of(c) | fields_of(c)
            for m in c.body:
                if isinstance(m, ast.FunctionDef | ast.AsyncFunctionDef) and (ps := m.args.posonlyargs + m.args.args):
                    used |= {x.attr for x in ast.walk(m) if isinstance(x, ast.Attribute) and isinstance(x.value, ast.Name) and x.value.id == ps[0].arg}
            theirs = theirs_of(lib, name)
            methods, fields = lib.private(name)
            found += [f"{name[0]}.{name[1]}.{n}" for n in sorted((used & (methods | fields)) - theirs) if not n.startswith("_snk_")]
    return found


def listed(lib: Library) -> list[tuple[Name, list[str], list[str]]]:
    got: list[tuple[Name, list[str], list[str]]] = []
    for name in sorted(lib.classes):
        methods, fields = lib.private(name)
        theirs = theirs_of(lib, name) | {n for n in methods | fields if n.startswith("_snk_")}
        if (methods | fields) - theirs:
            got.append((name, sorted(methods - theirs), sorted(fields - theirs)))
    return got


def port_text(names: list[tuple[Name, list[str], list[str]]]) -> str:
    out = ["# SPDX-License-Identifier: MIT",
           '"""The private names that our own standard library\'s classes have and CPython 3.14\'s have not, by the module and the class',
           '(compiler/ocaml/src/semantic/private_names.ml): written by tools/private_names.py; do not edit."""', "", "from __future__ import annotations", "",
           "NAMES: dict[str, str] = {"]
    for name, methods, fields in names:
        words = textwrap.wrap(" ".join(methods + fields), 110, break_long_words=False)
        if len(words) == 1:
            out.append(f'    "{name[0]}.{name[1]}": "{words[0]}",')
        else:
            out += [f'    "{name[0]}.{name[1]}": (', *(f'        "{w} "' for w in words[:-1]), f'        "{words[-1]}"', "    ),"]
    return "\n".join([*out, "}", ""])


def text(names: list[tuple[Name, list[str], list[str]]]) -> str:
    out = ["(* SPDX-License-Identifier: MIT *)",
           "(* The private methods and the private fields of the standard library's classes, their bases' among them, that CPython 3.14's\n"
           "   classes have not: written by tools/private_names.py; do not edit. *)", "", "let names = ["]
    for name, methods, fields in names:
        words = (" \\\n     ".join(textwrap.wrap(" ".join(s), 120, break_long_words=False)) for s in (methods, fields))
        out.append(f'  (("{name[0]}", "{name[1]}"),\n   ("{"\",\n    \"".join(words)}"));')
    return "\n".join([*out, "]", ""])


def main() -> int:
    if sys.version_info[:2] != (3, 14) or sys.platform != "linux":
        sys.exit("run it with CPython 3.14 on Linux")
    lib = Library()
    if wrong := found_by_text(lib):
        print("CPython's classes have no such names, and dynamic code finds them by their text: spell them _snk_x\n  " + "\n  ".join(wrong))
        return 1
    names = listed(lib)
    for out, new in ((OUT, text(names)), (PORT, port_text(names))):
        if "--check" not in sys.argv[1:]:
            out.write_text(new, encoding="utf-8", newline="\n")
        elif out.read_text(encoding="utf-8") != new:
            print(f"{out.relative_to(ROOT)} is not what stdlib/ and CPython have: run python tools/private_names.py")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
