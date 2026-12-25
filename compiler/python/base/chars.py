# SPDX-License-Identifier: MIT
"""The characters the scanners look for, as bytes. They read C++ text as bytes, as the OCaml does: an
index of a str makes a str, and takes time in proportion to its place when the text is not all
ASCII."""

from __future__ import annotations

from typing import Final

SPACE: Final = 0x20
QUOTE: Final = 0x22
APOSTROPHE: Final = 0x27
OPEN_PAREN: Final = 0x28
CLOSE_PAREN: Final = 0x29
COMMA: Final = 0x2C
MINUS: Final = 0x2D
SLASH: Final = 0x2F
ZERO: Final = 0x30
NINE: Final = 0x39
SEMICOLON: Final = 0x3B
LESS: Final = 0x3C
GREATER: Final = 0x3E
OPEN_BRACKET: Final = 0x5B
BACKSLASH: Final = 0x5C
CLOSE_BRACKET: Final = 0x5D
OPEN_BRACE: Final = 0x7B
CLOSE_BRACE: Final = 0x7D


def opens(c: int) -> bool:
    return c == OPEN_PAREN or c == OPEN_BRACE or c == OPEN_BRACKET


def closes(c: int) -> bool:
    return c == CLOSE_PAREN or c == CLOSE_BRACE or c == CLOSE_BRACKET


def is_ident(c: int) -> bool:
    """A character of an identifier: a letter, a digit or _."""
    return 0x61 <= c <= 0x7A or 0x41 <= c <= 0x5A or ZERO <= c <= NINE or c == 0x5F
