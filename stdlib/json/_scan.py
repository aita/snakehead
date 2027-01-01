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
error is a ScanError inside, which json.decoder raises as a JSONDecodeError.
"""

from typing import Any, Final

import sys

from snakehead.pragma import cpp
from snakehead.types import i64

__all__ = ["Scanner"]

# The characters of a number that every int holds: digits, or a sign and digits
_DIGITS: Final = 18 if sys.maxsize > 2147483647 else 9


# the characters of s whose UTF-8 is the bytes from a to b
@cpp("snakehead::re::part_of", raises=False, allocates="allocates a str")
def _part_of(s: str, a: i64, b: i64, /) -> str: ...


# the first byte of s's UTF-8 from `at` on that is a quote, a backslash or, with `controls`, a control
# character; the number of its bytes where there is none
@cpp("snakehead::re::json_plain_end", raises=False, allocates=None)
def _plain_end(s: str, at: i64, controls: bool, /) -> i64: ...


# the byte of s's UTF-8 at `at`, or 0 past its end
@cpp("snakehead::re::byte_or_none", raises=False, allocates=None)
def _at(s: str, at: i64, /) -> i64: ...


# part_of(s, a, b), the same str for the same characters: `names` holds them.
@cpp("snakehead::re::json_name", raises=False, allocates="allocates a str")
def _name(s: str, a: i64, b: i64, names: list[str], /) -> str: ...


# the place of that str in `shared`, where it is put if there is room, or -1
@cpp("snakehead::re::json_place", raises=False, allocates="allocates a str")
def _place(s: str, a: i64, b: i64, shared: list[str], /) -> i64: ...


# whether the bytes of s's UTF-8 from `at` on are the name's, and a quote after them
@cpp("snakehead::re::json_is_name", raises=False, allocates=None)
def _is_name(s: str, at: i64, name: str, /) -> bool: ...


@cpp("snakehead::re::str_size", raises=False, pure=True, allocates=None)
def _size(s: str, /) -> i64: ...


# The first short keys that documents had, each in one place for good, so that one read again is the same str (whose hash is
# known), and the place of the key that came after it the last time. Other keys are in a scanner's own table (_name).
_shared: Final[list[str]] = [""] * 4096
_after: Final[list[i64]] = [i64(0)] * 4096


# room for n entries in a new dict
@cpp("snakehead::re::json_room", raises=False, allocates="allocates a dict's table")
def _room(d: dict[str, Any], n: i64, /) -> None: ...


# how many keys the last object had that began with the key of that place: the room that the next one is made with
_counts: Final[list[int]] = [0] * 4096


def _says(text: str, pos: i64, word: str) -> bool:
    """Whether the word, of ASCII, is at byte pos."""
    for i in range(len(word)):
        if _at(text, pos + i) != _at(word, i64(i)):
            return False
    return True


class ScanError(Exception):
    """The document is not JSON at place pos (a byte's): msg as CPython says it. msg is "" where no
    value starts at pos (CPython's StopIteration, whose message its caller gives)."""

    def __init__(self, msg: str, pos: i64) -> None:
        super().__init__(msg)
        self.msg = msg
        self.pos = int(pos)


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
        self.strict = strict
        self.size = _size(text)
        self.ascii = int(self.size) == len(text)
        # each key that _shared has no place for, so that one read again is the same str (_name's table)
        self.names: list[str] = []
        self.found = i64(-1)   # the place in _shared of the key read last, or -1
        # the place after what was scanned last
        self.end = i64(0)
        # what stopped the last of document(), value_from() and string_from(), if anything did: a ScanError's
        self.failed: bool = False
        self.msg: str = ""
        self.at: int = 0

    # -- what json.decoder calls, whose places are characters'. A document that is no JSON is no exception here but `failed`:
    #    json.decoder raises its own (and on the register VM this module is compiled to C++, whose classes stay there)

    def document(self) -> Any:
        """The value that is the whole text, white space around it."""
        try:
            value = self.value(self.space(i64(0)))
            stop = self.space(self.end)
            if stop != self.size:
                raise ScanError("Extra data", stop)
        except ScanError as e:
            self.fail(e)
            return None
        return value

    def value_from(self, place: int) -> Any:
        try:
            return self.value(self.byte_at(place))
        except ScanError as e:
            self.fail(e)
            return None

    def string_from(self, place: int) -> str:
        try:
            return self.string(self.byte_at(place))
        except ScanError as e:
            self.fail(e)
            return ""

    def fail(self, e: ScanError) -> None:
        self.failed = True
        self.msg = e.msg
        self.at = self.place(e.pos)

    def stop(self) -> int:
        """The place after what was scanned last."""
        return self.place(int(self.end))

    def place(self, pos: int) -> int:
        """The character at byte pos: how many start before it."""
        size = int(self.size)
        if self.ascii:
            return pos
        n = 0
        for i in range(min(pos, size)):
            if _at(self.text, i64(i)) & 0xC0 != 0x80:
                n += 1
        return n + max(pos - size, 0)

    def byte_at(self, place: int) -> i64:
        """The byte where character `place` starts."""
        if self.ascii:
            return i64(place)
        n = 0
        size = int(self.size)
        for i in range(size):
            if _at(self.text, i64(i)) & 0xC0 != 0x80:
                if n == place:
                    return i64(i)
                n += 1
        return i64(size + place - n)

    def slice(self, start: i64, stop: i64) -> str:
        """The characters of the bytes from start to stop."""
        return _part_of(self.text, start, stop)

    def space(self, pos: i64) -> i64:
        """The first place from pos on that holds no white space."""
        text = self.text
        while True:
            c = _at(text, pos)
            if c != 32 and c != 10 and c != 13 and c != 9:
                return pos
            pos += 1

    def value(self, pos: i64, missing: str = "") -> Any:
        """The value that starts at pos; self.end is then the place after it. missing is the error's
        message where none starts there."""
        if pos >= self.size:
            raise ScanError(missing, pos)
        c = _at(self.text, pos)
        if c == 34:   # "
            return self.string(pos + 1)
        if c == 123:   # {
            return self.object(pos + 1)
        if c == 91:   # [
            return self.array(pos + 1)
        if c == 45 or 48 <= c <= 57:
            return self.number(pos, missing)
        if c == 110 and _says(self.text, pos, "null"):
            self.end = pos + 4
            return None
        if c == 116 and _says(self.text, pos, "true"):
            self.end = pos + 4
            return True
        if c == 102 and _says(self.text, pos, "false"):
            self.end = pos + 5
            return False
        if c == 78 and _says(self.text, pos, "NaN"):
            self.end = pos + 3
            return float("nan")
        if c == 73 and _says(self.text, pos, "Infinity"):
            self.end = pos + 8
            return float("inf")
        raise ScanError(missing, pos)

    def digits(self, pos: i64) -> i64:
        text = self.text
        while 48 <= _at(text, pos) <= 57:
            pos += 1
        return pos

    def number(self, start: i64, missing: str) -> Any:
        text = self.text
        # an int of few digits, as most are
        pos = start + 1 if _at(text, start) == 45 else start
        c = _at(text, pos)
        n = i64(0)
        most = pos + _DIGITS
        if 48 < c <= 57:
            while 48 <= c <= 57 and pos < most:
                n = n * 10 + (c - 48)
                pos += 1
                c = _at(text, pos)
            if c != 46 and c != 101 and c != 69 and not 48 <= c <= 57:
                self.end = pos
                return int(-n if _at(text, start) == 45 else n)
        pos = start
        if _at(text, pos) == 45:
            pos += 1
            if _says(self.text, pos, "Infinity"):
                self.end = pos + 8
                return float("-inf")
        if not 48 <= _at(text, pos) <= 57:
            raise ScanError(missing, start)
        pos = pos + 1 if _at(text, pos) == 48 else self.digits(pos)
        real = False
        if _at(text, pos) == 46 and 48 <= _at(text, pos + 1) <= 57:
            real = True
            pos = self.digits(pos + 1)
        if _at(text, pos) == 101 or _at(text, pos) == 69:
            at = pos + 1
            if _at(text, at) == 43 or _at(text, at) == 45:
                at += 1
            if 48 <= _at(text, at) <= 57:
                real = True
                pos = self.digits(at)
        self.end = pos
        digits = self.slice(start, pos)
        if real:
            return float(digits)
        return int(digits)

    def string(self, pos: i64) -> str:
        """The string whose first character is at pos, after its quote."""
        stop = _plain_end(self.text, pos, self.strict)
        if _at(self.text, stop) == 34:
            self.end = stop + 1
            return _part_of(self.text, pos, stop)
        return self.escaped(pos, self.plain(pos, pos - 1))

    def key(self, pos: i64) -> str:
        """The key whose first character is at pos, after its quote, and which does not follow the one before as it did."""
        text = self.text
        stop = _plain_end(text, pos, self.strict)
        written = _at(text, stop) == 34   # (as it is, without an escape)
        if written:
            self.end = stop + 1
        else:
            text = self.escaped(pos, self.plain(pos, pos - 1))
            pos = i64(0)
            stop = _size(text)
        # (in _shared are keys alone that every document may have as they are, without an escape)
        if _plain_end(text, pos, True) == stop:
            self.found = _place(text, pos, stop, _shared)
            if self.found >= 0:
                key = _shared[int(self.found)]
                # (another thread may have put a key of its own there meanwhile)
                if _is_name(text, pos, key) if written else key == text:
                    return key
        self.found = i64(-1)
        if not self.names:
            self.names = [""] * 16
        return _name(text, pos, stop, self.names)

    def plain(self, pos: i64, begin: i64) -> i64:
        """The first quote or backslash from pos on, in the string whose quote is at begin."""
        pos = _plain_end(self.text, pos, self.strict)
        if pos < self.size:
            if _at(self.text, pos) < 32:
                raise ScanError("Invalid control character at", pos)
            return pos
        raise ScanError("Unterminated string starting at", begin)

    def escaped(self, start: i64, stop: i64) -> str:
        """The string from start on, whose first backslash is at stop."""
        begin = start - 1
        chunks: list[str] = []
        while True:
            if stop > start:
                chunks.append(self.slice(start, stop))
            if _at(self.text, stop) == 34:
                self.end = stop + 1
                return "".join(chunks)
            chunks.append(self.escape(stop + 1, begin))
            start = self.end
            stop = self.plain(start, begin)

    def escape(self, pos: i64, begin: i64) -> str:
        """What the escape sequence after the backslash before pos is; self.end is after it."""
        text = self.text
        if pos >= self.size:
            raise ScanError("Unterminated string starting at", begin)
        c = _at(text, pos)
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
        if 0xD800 <= code <= 0xDBFF and pos + 1 < self.size and _at(text, pos) == 92 and _at(text, pos + 1) == 117:
            low = self.hex4(pos + 1)
            if 0xDC00 <= low <= 0xDFFF:
                code = 0x10000 + (((code - 0xD800) << 10) | (low - 0xDC00))
                pos += 6
        self.end = pos
        return chr(code)

    def hex4(self, pos: i64) -> int:
        """The four hexadecimal digits after the u at pos, which are not the document's end."""
        if pos + 5 >= self.size:
            raise ScanError("Invalid \\uXXXX escape", pos)
        code = 0
        for i in range(pos + 1, pos + 5):
            d = _hex_digit(int(_at(self.text, i64(i))))
            if d < 0:
                raise ScanError("Invalid \\uXXXX escape", pos)
            code = code * 16 + d
        return code

    def array(self, pos: i64) -> list[Any]:
        text = self.text
        values: list[Any] = []
        pos = self.space(pos)
        c = _at(text, pos)
        if c == 93:
            self.end = pos + 1
            return values
        while True:
            # (an array or an object in it called here: one call a level counts towards the recursion limit)
            if c == 34:
                values.append(self.string(pos + 1))
            elif c == 91:
                values.append(self.array(pos + 1))
            elif c == 123:
                values.append(self.object(pos + 1))
            else:
                values.append(self.value(pos, "Expecting value"))
            pos = self.end
            c = _at(text, pos)
            if c <= 32:
                pos = self.space(pos)
                c = _at(text, pos)
            if c == 93:
                self.end = pos + 1
                return values
            if c != 44:
                raise ScanError("Expecting ',' delimiter", pos)
            comma = pos
            pos += 1
            c = _at(text, pos)
            if c == 32:
                pos += 1
                c = _at(text, pos)
            if c <= 32:
                pos = self.space(pos)
                c = _at(text, pos)
            if c == 93:
                raise ScanError("Illegal trailing comma before end of array", comma)

    def object(self, pos: i64) -> dict[str, Any]:
        text = self.text
        pairs: dict[str, Any] = {}
        pos = self.space(pos)
        c = _at(text, pos)
        if c == 125:
            self.end = pos + 1
            return pairs
        if c != 34:
            raise ScanError("Expecting property name enclosed in double quotes", pos)
        first = i64(-1)   # the place in _shared of the first key, or -1
        last = i64(-1)    # of the key before
        while True:
            at = i64(0) if last < 0 else _after[int(last)]
            key = _shared[int(at)]
            if last >= 0 and _is_name(text, pos + 1, key):
                pos += _size(key) + 2
                last = at
            else:
                key = self.key(pos + 1)
                pos = self.end
                at = self.found
                if last >= 0 and at >= 0:
                    _after[int(last)] = at
                elif not pairs and at >= 0:
                    first = at
                    count = _counts[int(at)]
                    if count > 5:
                        _room(pairs, i64(count))
                last = at
            if _at(text, pos) != 58:
                pos = self.space(pos)
                if _at(text, pos) != 58:
                    raise ScanError("Expecting ':' delimiter", pos)
            pos += 1
            c = _at(text, pos)
            if c == 32:
                pos += 1
                c = _at(text, pos)
            if c <= 32:
                pos = self.space(pos)
                c = _at(text, pos)
            if c == 34:
                pairs[key] = self.string(pos + 1)
            elif c == 91:
                pairs[key] = self.array(pos + 1)
            elif c == 123:
                pairs[key] = self.object(pos + 1)
            else:
                pairs[key] = self.value(pos, "Expecting value")
            pos = self.end
            c = _at(text, pos)
            if c <= 32:
                pos = self.space(pos)
                c = _at(text, pos)
            if c == 125:
                self.end = pos + 1
                if first >= 0:
                    count = len(pairs)
                    _counts[int(first)] = count if count <= 64 else 0   # (a large one's room is not made for a guess)
                return pairs
            if c != 44:
                raise ScanError("Expecting ',' delimiter", pos)
            comma = pos
            pos += 1
            c = _at(text, pos)
            if c == 32:
                pos += 1
                c = _at(text, pos)
            if c <= 32:
                pos = self.space(pos)
                c = _at(text, pos)
            if c == 125:
                raise ScanError("Illegal trailing comma before end of object", comma)
            if c != 34:
                raise ScanError("Expecting property name enclosed in double quotes", pos)
