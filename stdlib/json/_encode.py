# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""json's encoder of plain values: None, bools, ints, floats, strs, and lists and dicts of them
(json.encoder takes the rest: tuples, dicts of other keys, default(), circular references).

Adapted from CPython 3.14's Lib/json/encoder.py (_make_iterencode, py_encode_basestring and
py_encode_basestring_ascii).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: a class writing into one buffer instead of closures that yield; the
strings' escapes by hand instead of by regular expressions.
"""

from typing import Any

from snakehead.pragma import cpp

__all__ = ["PlainEncoder", "encode_basestring", "encode_basestring_ascii", "float_text"]

_HEX = "0123456789abcdef"
# lists and dicts deeper than this go to json.encoder, which looks for circular references (a level
# is two calls, and WebAssembly has 200)
_DEPTH = 50


# the bytes of s at the end of out
@cpp("snakehead::re::json_put", raises=False, allocates="grows the text")
def _put(out: bytearray, s: str, /) -> None: ...


# s in quotes with its escapes at the end of out (with `ascii`, of each character that is not ASCII too)
@cpp("snakehead::re::json_quote", raises=False, allocates="grows the text")
def _quote(out: bytearray, s: str, ascii: bool, /) -> None: ...


# the str whose UTF-8 out holds
@cpp("snakehead::re::json_text", raises=False, allocates="allocates a str")
def _text(out: bytearray, /) -> str: ...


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
        self.out = bytearray()

    def encode(self, o: Any) -> str | None:
        """o's JSON text, or None where json.encoder has to make it."""
        self.out = bytearray()
        try:
            self.value(o, 0)
        except _Other:
            return None
        return _text(self.out)

    def value(self, o: Any, level: int) -> None:
        out = self.out
        if isinstance(o, str):
            _quote(out, o, self.ensure_ascii)
        elif o is None:
            _put(out, "null")
        elif isinstance(o, bool):
            _put(out, "true" if o else "false")
        elif isinstance(o, int):
            _put(out, str(o))
        elif isinstance(o, float):
            if not self.allow_nan and (o != o or o == float("inf") or o == float("-inf")):
                raise _Other   # json.encoder's notes name where it is
            # (float_text() written out: the formal check cannot tell that a float taken out of `o` is no object)
            _put(out, "NaN" if o != o else "Infinity" if o == float("inf") else "-Infinity" if o == float("-inf") else repr(o))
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
            _put(out, "[]")
            return
        if level >= _DEPTH:
            raise _Other
        _put(out, "[")
        separator = self.item_separator
        indent = self.indent
        if indent is not None:
            newline = "\n" + indent * (level + 1)
            separator += newline
            _put(out, newline)
        first = True
        for o in items:
            if first:
                first = False
            else:
                _put(out, separator)
            self.value(o, level + 1)
        if indent is not None:
            _put(out, "\n" + indent * level)
        _put(out, "]")

    def object(self, items: dict[str, Any], level: int) -> None:
        out = self.out
        if not items:
            _put(out, "{}")
            return
        if level >= _DEPTH:
            raise _Other
        _put(out, "{")
        separator = self.item_separator
        indent = self.indent
        if indent is not None:
            newline = "\n" + indent * (level + 1)
            separator += newline
            _put(out, newline)
        first = True
        if self.sort_keys:
            items = {k: items[k] for k in sorted(items)}
        for k, v in items.items():
            if first:
                first = False
            else:
                _put(out, separator)
            _quote(out, k, self.ensure_ascii)
            _put(out, self.key_separator)
            self.value(v, level + 1)
        if indent is not None:
            _put(out, "\n" + indent * level)
        _put(out, "}")
