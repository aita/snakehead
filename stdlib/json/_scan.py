# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""json's scanner: a JSON document's text to its value, where no hook is given (json.decoder
takes CPython's own code for the rest).

It walks the document's UTF-8 bytes, whose index is direct whatever characters they hold (a str of
other characters than ASCII is walked to its i-th). A place in the document is a byte's here;
`Scanner.place` gives the character's, which CPython's errors name.

Adapted from CPython 3.14's Lib/json/scanner.py and Lib/json/decoder.py (the grammar and the order
of its checks) and Modules/_json.c (scanstring_unicode's messages and places).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: a class over bytes instead of closures over regular expressions; an
error is a ScanError, which json.decoder raises as a JSONDecodeError.
"""

from typing import Any, Final

import sys

from snakehead.pragma import cpp
from snakehead.types import i64

__all__ = ["ScanError", "Scanner"]

# The characters of a number that every int holds: digits, or a sign and digits
_DIGITS: Final = 18 if sys.maxsize > 2147483647 else 9


# the characters of s whose UTF-8 is the bytes from a to b
@cpp("snakehead::re::part_of", raises=False, allocates="allocates a str")
def _part_of(s: str, a: i64, b: i64, /) -> str: ...


# the first byte of s's UTF-8 from `at` on that is a quote, a backslash or, with `controls`, a control
# character; the number of its bytes where there is none
@cpp("snakehead::re::json_plain_end", raises=False, allocates=None)
def _plain_end(s: str, at: i64, controls: bool, /) -> i64: ...


class ScanError(Exception):
    """The document is not JSON at place pos (a byte's): msg as CPython says it. msg is "" where no
    value starts at pos (CPython's StopIteration, whose message its caller gives)."""

    def __init__(self, msg: str, pos: int) -> None:
        super().__init__(msg)
        self.msg = msg
        self.pos = pos


def _hex_digit(c: int) -> int:
    if 48 <= c <= 57:
        return c - 48
    if 97 <= c <= 102:
        return c - 87
    if 65 <= c <= 70:
        return c - 55
    return -1


class Scanner:
    def __init__(self, text: str, strict: bool) -> None:
        self.text = text
        self.data = text.encode("utf-8", "surrogatepass")
        self.strict = strict
        self.ascii = len(self.data) == len(text)
        self.size = len(self.data)
        # each key that was read, so that one read again is the same str
        self.keys: dict[str, str] = {}
        # the place after what was scanned last
        self.end = 0

    def place(self, pos: int) -> int:
        """The character at byte pos: how many start before it."""
        if self.ascii:
            return pos
        n = 0
        for i in range(min(pos, self.size)):
            if self.data[i] & 0xC0 != 0x80:
                n += 1
        return n + max(pos - self.size, 0)

    def byte_at(self, place: int) -> int:
        """The byte where character `place` starts."""
        if self.ascii:
            return place
        n = 0
        for i in range(self.size):
            if self.data[i] & 0xC0 != 0x80:
                if n == place:
                    return i
                n += 1
        return self.size + place - n

    def slice(self, start: int, stop: int) -> str:
        """The characters of the bytes from start to stop."""
        return _part_of(self.text, i64(start), i64(stop))

    def space(self, pos: int) -> int:
        """The first place from pos on that holds no white space."""
        data = self.data
        while pos < self.size:
            c = data[pos]
            if c != 32 and c != 10 and c != 13 and c != 9:
                break
            pos += 1
        return pos

    def value(self, pos: int, missing: str = "") -> Any:
        """The value that starts at pos; self.end is then the place after it. missing is the error's
        message where none starts there."""
        if pos >= self.size:
            raise ScanError(missing, pos)
        c = self.data[pos]
        if c == 34:   # "
            return self.string(pos + 1)
        if c == 123:   # {
            return self.object(pos + 1)
        if c == 91:   # [
            return self.array(pos + 1)
        if c == 45 or 48 <= c <= 57:
            return self.number(pos, missing)
        if c == 110 and self.data.startswith(b"null", pos):
            self.end = pos + 4
            return None
        if c == 116 and self.data.startswith(b"true", pos):
            self.end = pos + 4
            return True
        if c == 102 and self.data.startswith(b"false", pos):
            self.end = pos + 5
            return False
        if c == 78 and self.data.startswith(b"NaN", pos):
            self.end = pos + 3
            return float("nan")
        if c == 73 and self.data.startswith(b"Infinity", pos):
            self.end = pos + 8
            return float("inf")
        raise ScanError(missing, pos)

    def digits(self, pos: int) -> int:
        data = self.data
        while pos < self.size and 48 <= data[pos] <= 57:
            pos += 1
        return pos

    def number(self, start: int, missing: str) -> Any:
        data = self.data
        size = self.size
        pos = start
        if data[pos] == 45:
            pos += 1
            if self.data.startswith(b"Infinity", pos):
                self.end = pos + 8
                return float("-inf")
        if pos >= size or not 48 <= data[pos] <= 57:
            raise ScanError(missing, start)
        pos = pos + 1 if data[pos] == 48 else self.digits(pos)
        real = False
        if pos + 1 < size and data[pos] == 46 and 48 <= data[pos + 1] <= 57:
            real = True
            pos = self.digits(pos + 1)
        if pos + 1 < size and (data[pos] == 101 or data[pos] == 69):
            at = pos + 1
            if data[at] == 43 or data[at] == 45:
                at += 1
            if at < size and 48 <= data[at] <= 57:
                real = True
                pos = self.digits(at)
        self.end = pos
        if not real and pos - start <= _DIGITS:
            n = 0
            for i in range(start, pos):
                if data[i] != 45:
                    n = n * 10 + (data[i] - 48)
            return -n if data[start] == 45 else n
        text = self.slice(start, pos)
        if real:
            return float(text)
        return int(text)

    def string(self, pos: int) -> str:
        """The string whose first character is at pos, after its quote."""
        stop = self.plain(pos, pos - 1)
        if self.data[stop] == 34:
            self.end = stop + 1
            return self.slice(pos, stop)
        return self.escaped(pos, stop)

    def plain(self, pos: int, begin: int) -> int:
        """The first quote or backslash from pos on, in the string whose quote is at begin."""
        pos = int(_plain_end(self.text, i64(pos), self.strict))
        if pos < self.size:
            if self.data[pos] < 32:
                raise ScanError("Invalid control character at", pos)
            return pos
        raise ScanError("Unterminated string starting at", begin)

    def escaped(self, start: int, stop: int) -> str:
        """The string from start on, whose first backslash is at stop."""
        begin = start - 1
        chunks: list[str] = []
        while True:
            if stop > start:
                chunks.append(self.slice(start, stop))
            if self.data[stop] == 34:
                self.end = stop + 1
                return "".join(chunks)
            chunks.append(self.escape(stop + 1, begin))
            start = self.end
            stop = self.plain(start, begin)

    def escape(self, pos: int, begin: int) -> str:
        """What the escape sequence after the backslash before pos is; self.end is after it."""
        data = self.data
        if pos >= self.size:
            raise ScanError("Unterminated string starting at", begin)
        c = data[pos]
        self.end = pos + 1
        if c == 110:
            return "\n"
        if c == 34:
            return '"'
        if c == 92:
            return "\\"
        if c == 47:
            return "/"
        if c == 116:
            return "\t"
        if c == 114:
            return "\r"
        if c == 98:
            return "\b"
        if c == 102:
            return "\f"
        if c != 117:
            raise ScanError("Invalid \\escape", pos - 1)
        code = self.hex4(pos)
        pos += 5
        if 0xD800 <= code <= 0xDBFF and pos + 1 < self.size and data[pos] == 92 and data[pos + 1] == 117:
            low = self.hex4(pos + 1)
            if 0xDC00 <= low <= 0xDFFF:
                code = 0x10000 + (((code - 0xD800) << 10) | (low - 0xDC00))
                pos += 6
        self.end = pos
        return chr(code)

    def hex4(self, pos: int) -> int:
        """The four hexadecimal digits after the u at pos, which are not the document's end."""
        if pos + 5 >= self.size:
            raise ScanError("Invalid \\uXXXX escape", pos)
        code = 0
        for i in range(pos + 1, pos + 5):
            d = _hex_digit(self.data[i])
            if d < 0:
                raise ScanError("Invalid \\uXXXX escape", pos)
            code = code * 16 + d
        return code

    def array(self, pos: int) -> list[Any]:
        data = self.data
        size = self.size
        values: list[Any] = []
        pos = self.space(pos)
        if pos < size and data[pos] == 93:
            self.end = pos + 1
            return values
        while True:
            # (an array or an object in it called here: one call a level counts towards the recursion limit)
            c = data[pos] if pos < size else 0
            if c == 91:
                values.append(self.array(pos + 1))
            elif c == 123:
                values.append(self.object(pos + 1))
            else:
                values.append(self.value(pos, "Expecting value"))
            pos = self.space(self.end)
            c = data[pos] if pos < size else 0
            if c == 93:
                self.end = pos + 1
                return values
            if c != 44:
                raise ScanError("Expecting ',' delimiter", pos)
            comma = pos
            pos = self.space(pos + 1)
            if pos < size and data[pos] == 93:
                raise ScanError("Illegal trailing comma before end of array", comma)

    def object(self, pos: int) -> dict[str, Any]:
        data = self.data
        size = self.size
        pairs: dict[str, Any] = {}
        pos = self.space(pos)
        c = data[pos] if pos < size else 0
        if c == 125:
            self.end = pos + 1
            return pairs
        if c != 34:
            raise ScanError("Expecting property name enclosed in double quotes", pos)
        while True:
            key = self.string(pos + 1)
            key = self.keys.setdefault(key, key)
            pos = self.space(self.end)
            if pos >= size or data[pos] != 58:
                raise ScanError("Expecting ':' delimiter", pos)
            pos = self.space(pos + 1)
            c = data[pos] if pos < size else 0
            if c == 91:
                pairs[key] = self.array(pos + 1)
            elif c == 123:
                pairs[key] = self.object(pos + 1)
            else:
                pairs[key] = self.value(pos, "Expecting value")
            pos = self.space(self.end)
            c = data[pos] if pos < size else 0
            if c == 125:
                self.end = pos + 1
                return pairs
            if c != 44:
                raise ScanError("Expecting ',' delimiter", pos)
            comma = pos
            pos = self.space(pos + 1)
            c = data[pos] if pos < size else 0
            if c == 125:
                raise ScanError("Illegal trailing comma before end of object", comma)
            if c != 34:
                raise ScanError("Expecting property name enclosed in double quotes", pos)
