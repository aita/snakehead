# SPDX-License-Identifier: MIT AND PSF-2.0
"""json's encoder of plain values: None, bools, ints, floats, strs, and lists and dicts of them
(json.encoder takes the rest: tuples, dicts of other keys, default(), circular references).

Adapted from CPython 3.14's Lib/json/encoder.py (_make_iterencode, py_encode_basestring and
py_encode_basestring_ascii).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: a class writing into one list instead of closures that yield; the
strings' escapes by hand instead of by regular expressions.
"""

from typing import Any

__all__ = ["PlainEncoder", "encode_basestring", "encode_basestring_ascii", "float_text"]

_HEX = "0123456789abcdef"
# lists and dicts deeper than this go to json.encoder, which looks for circular references (a level
# is two calls, and WebAssembly has 200)
_DEPTH = 50


class _Other(Exception):
    """A value json.encoder has to encode."""


def _escape(c: int) -> str:
    if c == 34:
        return '\\"'
    if c == 92:
        return "\\\\"
    if c == 10:
        return "\\n"
    if c == 13:
        return "\\r"
    if c == 9:
        return "\\t"
    if c == 12:
        return "\\f"
    if c == 8:
        return "\\b"
    return "\\u" + _HEX[c >> 12 & 15] + _HEX[c >> 8 & 15] + _HEX[c >> 4 & 15] + _HEX[c & 15]


def _plain(s: str) -> bool:
    """Whether no character of s needs an escape (False may be wrong: a character that is not
    printable and needs none)."""
    return s.isprintable() and '"' not in s and "\\" not in s


def _plain_ascii(s: str) -> bool:
    return s.isascii() and _plain(s)


def encode_basestring(s: str) -> str:
    """Return a JSON representation of a Python string"""
    if _plain(s):
        return '"' + s + '"'
    return '"' + "".join([_escape(ord(ch)) if ch < " " or ch == '"' or ch == "\\" else ch for ch in s]) + '"'


def encode_basestring_ascii(s: str) -> str:
    """Return an ASCII-only JSON representation of a Python string"""
    if _plain_ascii(s):
        return '"' + s + '"'
    out: list[str] = []
    for ch in s:
        n = ord(ch)
        if n < 32 or n == 34 or n == 92 or 126 < n < 0x10000:
            out.append(_escape(n))
        elif n < 127:
            out.append(ch)
        else:   # a surrogate pair
            n -= 0x10000
            out.append(_escape(0xD800 | n >> 10))
            out.append(_escape(0xDC00 | n & 0x3FF))
    return '"' + "".join(out) + '"'


def float_text(o: float, allow_nan: bool) -> str:
    if o != o:
        text = "NaN"
    elif o == float("inf"):
        text = "Infinity"
    elif o == float("-inf"):
        text = "-Infinity"
    else:
        return repr(o)
    if not allow_nan:
        raise ValueError("Out of range float values are not JSON compliant: " + repr(o))
    return text


class PlainEncoder:
    def __init__(self, ensure_ascii: bool, allow_nan: bool, sort_keys: bool, indent: str | None, item_separator: str, key_separator: str) -> None:
        self.ensure_ascii = ensure_ascii
        self.allow_nan = allow_nan
        self.sort_keys = sort_keys
        self.indent = indent
        self.item_separator = item_separator
        self.key_separator = key_separator
        self.out: list[str] = []

    def encode(self, o: Any) -> str | None:
        """o's JSON text, or None where json.encoder has to make it."""
        self.out = []
        try:
            self.value(o, 0)
        except _Other:
            return None
        return "".join(self.out)

    def string(self, s: str) -> None:
        out = self.out
        if _plain_ascii(s) if self.ensure_ascii else _plain(s):
            out.append('"')
            out.append(s)
            out.append('"')
        else:
            out.append(encode_basestring_ascii(s) if self.ensure_ascii else encode_basestring(s))

    def value(self, o: Any, level: int) -> None:
        out = self.out
        if isinstance(o, str):
            self.string(o)
        elif o is None:
            out.append("null")
        elif isinstance(o, bool):
            out.append("true" if o else "false")
        elif isinstance(o, int):
            out.append(str(o))
        elif isinstance(o, float):
            if not self.allow_nan and (o != o or o == float("inf") or o == float("-inf")):
                raise _Other   # json.encoder's notes name where it is
            out.append(float_text(o, True))
        elif isinstance(o, list):
            self.array(o, level)
        elif isinstance(o, dict):
            try:
                items: dict[str, Any] = o
            except TypeError:   # Snakehead's, for a dict that has other keys than strs
                raise _Other from None
            self.object(items, level)
        else:
            raise _Other

    def array(self, items: list[Any], level: int) -> None:
        out = self.out
        if not items:
            out.append("[]")
            return
        if level >= _DEPTH:
            raise _Other
        out.append("[")
        separator = self.item_separator
        indent = self.indent
        if indent is not None:
            newline = "\n" + indent * (level + 1)
            separator += newline
            out.append(newline)
        first = True
        for o in items:
            if first:
                first = False
            else:
                out.append(separator)
            self.value(o, level + 1)
        if indent is not None:
            out.append("\n" + indent * level)
        out.append("]")

    def object(self, items: dict[str, Any], level: int) -> None:
        out = self.out
        if not items:
            out.append("{}")
            return
        if level >= _DEPTH:
            raise _Other
        out.append("{")
        separator = self.item_separator
        indent = self.indent
        if indent is not None:
            newline = "\n" + indent * (level + 1)
            separator += newline
            out.append(newline)
        first = True
        if self.sort_keys:
            items = {k: items[k] for k in sorted(items)}
        for k, v in items.items():
            if first:
                first = False
            else:
                out.append(separator)
            self.string(k)
            out.append(self.key_separator)
            self.value(v, level + 1)
        if indent is not None:
            out.append("\n" + indent * level)
        out.append("}")
