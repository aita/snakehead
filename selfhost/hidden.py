# SPDX-License-Identifier: MIT
"""The names of the locals the checker makes itself (Context.Hidden in compiler/lib/semantic/context.ml): each begins with
"$", which no name of a program does, and most end in the place of what they are made for."""

from __future__ import annotations

from pyast import Loc

REST_KEY = "$rest_key"  # the key and the value of each item a mapping pattern's **rest takes
REST_VALUE = "$rest_value"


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
