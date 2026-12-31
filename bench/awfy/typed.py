# SPDX-License-Identifier: MIT
"""The programs of are-we-fast-yet with type hints: the suite's files with the hints of hints.json, and nothing else changed.

The files themselves are not here; one with hints keeps the licence of the file it was made from. hints.json says, for each
program and file, where a hint goes. No other edit can be written in it:

    "imports": "Callable, cast"          from typing import ..., the first statement after the comments and docstring
    "Vector": "T"                        class Vector[T]:
    "_tree_minimum[]": "K, V"            def _tree_minimum[K, V](...)
    "Vector.at": "T | None"              the result
    "Vector.at(idx)": "int"              a parameter
    "Vector.__init__ self._storage": "list[T | None] | None"    the first assignment to it in that function ("" is the module)

    python bench/awfy/typed.py DIR       write the programs with hints into DIR, one directory each
"""
from __future__ import annotations

import ast
import json
import sys
from pathlib import Path

HINTS = Path(__file__).with_name("hints.json")


def programs() -> dict[str, dict[str, dict[str, str]]]:
    found: dict[str, dict[str, dict[str, str]]] = json.loads(HINTS.read_text(encoding="utf-8"))
    return found


def hinted(text: str, hints: dict[str, str]) -> str:
    """The text with the hints, each written where its name says."""
    lines = text.split("\n")
    at: dict[str, tuple[int, int, str]] = {}   # name of a place: the end of what the hint follows, and what stands before the hint

    def walk(node: ast.AST, scope: str) -> None:
        for child in ast.iter_child_nodes(node):
            if isinstance(child, ast.ClassDef):
                name = f"{scope}.{child.name}".lstrip(".")
                at[name] = (child.lineno - 1, child.col_offset + len("class ") + len(child.name), "[")
                walk(child, name)
            elif isinstance(child, ast.FunctionDef):
                name = f"{scope}.{child.name}".lstrip(".")
                at[f"{name}[]"] = (child.lineno - 1, child.col_offset + len("def ") + len(child.name), "[")
                for a in (*child.args.args, *child.args.kwonlyargs):
                    at[f"{name}({a.arg})"] = ((a.end_lineno or 0) - 1, a.end_col_offset or 0, ": ")
                # (the parenthesis that ends the parameters is the last before the body, and nothing but a colon follows it)
                row = child.body[0].lineno - 2
                while not lines[row].rstrip().endswith("):"):
                    row -= 1
                at[name] = (row, lines[row].rindex("):") + 1, " -> ")
                walk(child, name)
            else:
                if isinstance(child, ast.Assign) and len(child.targets) == 1 and isinstance(child.targets[0], (ast.Name, ast.Attribute)):
                    target = child.targets[0]
                    at.setdefault(f"{scope} {ast.unparse(target)}", ((target.end_lineno or 0) - 1, target.end_col_offset or 0, ": "))
                walk(child, scope)

    tree = ast.parse(text)
    walk(tree, "")
    edits = []
    for name, hint in hints.items():
        if name == "imports":
            first = next(s for s in tree.body if not (isinstance(s, ast.Expr) and isinstance(s.value, ast.Constant)))
            edits.append((first.lineno - 1, 0, f"from __future__ import annotations\n\nfrom typing import {hint}\n\n" if hint else "from __future__ import annotations\n\n"))
        elif name not in at:
            raise SystemExit(f"hints.json: there is no {name!r}")
        else:
            row, column, before = at[name]
            edits.append((row, column, f"{before}{hint}" + ("]" if before == "[" else "")))
    for row, column, new in sorted(edits, reverse=True):
        lines[row] = lines[row][:column] + new + lines[row][column:]
    return "\n".join(lines)


def main() -> int:
    import measure
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    suite = measure.Suite({})
    for name in programs():
        suite.copy(name, True, Path(sys.argv[1]) / name)
    return 0


if __name__ == "__main__":
    sys.exit(main())
