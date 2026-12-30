# SPDX-License-Identifier: MIT
"""The names of what the compiler makes of a definition and puts beside it, in its module (compiler/ocaml/src/syntax/made.ml): a
decorated function's def and its decorators' arguments, a default value, a class's attribute, a cache. Each says which
definition it is of, and two that are made of different things differ: f_a's b is not f's a_b. In a part that is itself such
a name a "$" before "_" or "S" is written "$S"."""

from __future__ import annotations

DECORATED = "_decorated_"
CLASS_ATTR = "_dyncls_"
DEFAULT = "_dyndef_"  # dynamic code's


def quote(part: str) -> str:
    out: list[str] = []
    for i, c in enumerate(part):
        out.append(c)
        if c == "$" and i + 1 < len(part) and part[i + 1] in "_S":
            out.append("S")
    return "".join(out)


def path(parts: list[str]) -> str:
    return "$_".join([quote(p) for p in parts])


def made(kind: str, parts: list[str]) -> str:
    return kind + path(parts)


def parts_of(kind: str, name: str) -> list[str]:
    """The parts of a name of this kind, or none."""
    if not name.startswith(kind):
        return []
    return [p.replace("$S", "$") for p in name[len(kind) :].split("$_")]
