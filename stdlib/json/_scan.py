# SPDX-License-Identifier: MIT AND PSF-2.0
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

__all__ = ["ScanError", "Scanner"]

# The characters of a number that every int holds: digits, or a sign and digits
_DIGITS: Final = 18 if sys.maxsize > 2147483647 else 9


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
        if self.ascii:
            return self.text[start:stop]
        return self.data[start:stop].decode("utf-8", "surrogatepass")

    def space(self, pos: int) -> int:
        """The first place from pos on that holds no white space."""
        data = self.data
        while pos < self.size:
            c = data[pos]
            if c != 32 and c != 10 and c != 13 and c != 9:
                break
            pos += 1
        return pos

    def value(self, pos: int) -> Any:
        """The value that starts at pos; self.end is then the place after it."""
        if pos >= self.size:
            raise ScanError("", pos)
        c = self.data[pos]
        if c == 34:   # "
            return self.string(pos + 1)
        if c == 123:   # {
            return self.object(pos + 1)
        if c == 91:   # [
            return self.array(pos + 1)
        if c == 45 or 48 <= c <= 57:
            return self.number(pos)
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
        raise ScanError("", pos)

    def digits(self, pos: int) -> int:
        data = self.data
        while pos < self.size and 48 <= data[pos] <= 57:
            pos += 1
        return pos

    def number(self, start: int) -> Any:
        data = self.data
        size = self.size
        pos = start
        if data[pos] == 45:
            pos += 1
            if self.data.startswith(b"Infinity", pos):
                self.end = pos + 8
                return float("-inf")
        if pos >= size or not 48 <= data[pos] <= 57:
            raise ScanError("", start)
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
        data = self.data
        size = self.size
        begin = pos - 1
        chunks: list[str] = []
        start = pos
        while True:
            while pos < size:
                c = data[pos]
                if c == 34 or c == 92 or c < 32:
                    break
                pos += 1
            if pos >= size:
                raise ScanError("Unterminated string starting at", begin)
            c = data[pos]
            if c == 34:
                self.end = pos + 1
                last = self.slice(start, pos)
                if not chunks:
                    return last
                chunks.append(last)
                return "".join(chunks)
            if c != 92:
                if self.strict:
                    raise ScanError("Invalid control character at", pos)
                pos += 1
                continue
            if pos > start:
                chunks.append(self.slice(start, pos))
            chunks.append(self.escape(pos + 1, begin))
            pos = self.end
            start = pos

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

    def item(self, pos: int) -> Any:
        """A value inside an array or an object: one must start at pos."""
        try:
            return self.value(pos)
        except ScanError as e:
            if e.msg != "":
                raise
            raise ScanError("Expecting value", e.pos) from None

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
                values.append(self.item(pos))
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
                pairs[key] = self.item(pos)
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
