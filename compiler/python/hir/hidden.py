# SPDX-License-Identifier: MIT
"""The names of the locals the checker makes itself (Context.Hidden in compiler/ocaml/src/semantic/context.ml): each begins with
"$", which no name of a program does, and most end in the place of what they are made for. And what a name says of itself
(names.ml): a module of its own, without the table of macros that names.py has."""

from __future__ import annotations

from syntax.pyast import Loc

REST_KEY = "$rest_key"  # the key and the value of each item a mapping pattern's **rest takes
REST_VALUE = "$rest_value"


def hidden(s: str) -> str:
    """A name of the compiler's own, which no program can write."""
    return "$" + s


def is_hidden(name: str) -> bool:
    return name.startswith("$")


def holds_operand(name: str) -> bool:
    """Whether it is a temporary an assignment expression made: of an operand read before it, or of the value it binds."""
    return name.startswith("$held") or name.startswith("$bound_value") or name.startswith("$walrus")


def is_made(name: str) -> bool:
    """Whether a function of this name is the compiler's own: not the def of a generic overload, the program's code."""
    return is_hidden(name) and not name.startswith("$ov")


def subject(loc: Loc) -> str:
    """A match statement's subject, evaluated once."""
    return f"$subject_{loc.line}_{loc.col}"


def subject_item(k: int, loc: Loc) -> str:
    return f"$subject{k}_{loc.line}_{loc.col}"


def part(what: str, loc: Loc) -> str:
    """A part of the subject that a pattern tests further."""
    return f"$part_{what}_{loc.line}_{loc.col}"


def matched(loc: Loc) -> str:
    """Whether a case has matched, where a later case cannot be an elif."""
    return f"$matched_{loc.line}_{loc.col}"


def matched_alt(loc: Loc) -> str:
    """Whether an alternative of a | pattern has matched."""
    return f"$matched_alt_{loc.line}_{loc.col}"


def is_matched_alt(name: str) -> bool:
    return name.startswith("$matched_alt_")
