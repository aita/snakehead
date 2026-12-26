# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""Implementation of JSONDecoder

A document read with no hook is scanned by json._scan, typed code; one with a hook (object_hook,
object_pairs_hook, parse_int, parse_float, parse_constant) by CPython's own functions, here.

Adapted from CPython 3.14's Lib/json/decoder.py and Lib/json/scanner.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: dynamic code with typeshed's types on the public
signatures; the regular expressions by hand; JSONObject and JSONArray take the decoder instead of
the parts of it they use.
"""

import sys
from typing import Any

from json._scan import ScanError, Scanner

# (scanstring: only names in __all__ are exported from a C++ module)
__all__ = ["JSONDecoder", "JSONDecodeError", "py_scanstring", "scanstring"]

NaN = float("nan")
PosInf = float("inf")
NegInf = float("-inf")


class JSONDecodeError(ValueError):
    """Subclass of ValueError with the following additional properties:

    msg: The unformatted error message
    doc: The JSON document being parsed
    pos: The start index of doc where parsing failed
    lineno: The line corresponding to pos
    colno: The column corresponding to pos

    """

    def __init__(self, msg: str, doc: str, pos: int) -> None:
        lineno: int = doc[:pos].count("\n") + 1
        colno: int = pos - doc[:pos].rfind("\n")
        super().__init__(f"{msg}: line {lineno} column {colno} (char {pos})")
        self.msg: str = msg
        self.doc: str = doc
        self.pos: int = pos
        self.lineno: int = lineno
        self.colno: int = colno


_CONSTANTS = {
    '-Infinity': NegInf,
    'Infinity': PosInf,
    'NaN': NaN,
}

WHITESPACE_STR = ' \t\n\r'


def _space(s: str, end: int) -> int:
    # WHITESPACE.match(s, end).end(), where an end past the text is its end
    size: int = len(s)
    if end > size:
        return size
    while end < size and s[end] in WHITESPACE_STR:
        end += 1
    return end


def py_scanstring(s, end, strict=True):
    """Scan the string s for a JSON string. End is the index of the
    character in s after the quote that started the JSON string.
    Unescapes all valid JSON string escape sequences and raises ValueError
    on attempt to decode an invalid string. If strict is False then literal
    control characters are allowed in the string.

    Returns a tuple of the decoded string and the index of the character in s
    after the end quote."""
    if end > sys.maxsize:
        raise OverflowError("Python int too large to convert to C ssize_t")
    if end < 0 or end > len(s):
        raise ValueError("end is out of bounds")
    scanner = Scanner(s, bool(strict))
    try:
        text = scanner.string(scanner.byte_at(end))
    except ScanError as e:
        raise JSONDecodeError(e.msg, s, scanner.place(e.pos)) from None
    return text, scanner.place(scanner.end)


scanstring = py_scanstring


def JSONObject(decoder, s, end):
    object_hook = decoder.object_hook
    object_pairs_hook = decoder.object_pairs_hook
    _ws = WHITESPACE_STR
    pairs = []
    # Use a slice to prevent IndexError from being raised, the following
    # check will raise a more specific ValueError if the string is empty
    nextchar = s[end:end + 1]
    # Normally we expect nextchar == '"'
    if nextchar != '"':
        if nextchar and nextchar in _ws:
            end = _space(s, end)
            nextchar = s[end:end + 1]
        # Trivial empty object
        if nextchar == '}':
            if object_pairs_hook is not None:
                result = object_pairs_hook(pairs)
                return result, end + 1
            pairs = {}
            if object_hook is not None:
                pairs = object_hook(pairs)
            return pairs, end + 1
        elif nextchar != '"':
            raise JSONDecodeError(
                "Expecting property name enclosed in double quotes", s, end)
    end += 1
    while True:
        key, end = scanstring(s, end, decoder.strict)
        # To skip some function call overhead we optimize the fast paths where
        # the JSON key separator is ": " or just ":".
        if s[end:end + 1] != ':':
            end = _space(s, end)
            if s[end:end + 1] != ':':
                raise JSONDecodeError("Expecting ':' delimiter", s, end)
        end += 1

        try:
            if s[end] in _ws:
                end += 1
                if s[end] in _ws:
                    end = _space(s, end + 1)
        except IndexError:
            pass

        try:
            value, end = _scan_once(decoder, s, end)
        except StopIteration as err:
            raise JSONDecodeError("Expecting value", s, err.value) from None
        pairs.append((key, value))
        try:
            nextchar = s[end]
            if nextchar in _ws:
                end = _space(s, end + 1)
                nextchar = s[end]
        except IndexError:
            nextchar = ''
        end += 1

        if nextchar == '}':
            break
        elif nextchar != ',':
            raise JSONDecodeError("Expecting ',' delimiter", s, end - 1)
        comma_idx = end - 1
        end = _space(s, end)
        nextchar = s[end:end + 1]
        end += 1
        if nextchar != '"':
            if nextchar == '}':
                raise JSONDecodeError("Illegal trailing comma before end of object", s, comma_idx)
            raise JSONDecodeError(
                "Expecting property name enclosed in double quotes", s, end - 1)
    if object_pairs_hook is not None:
        result = object_pairs_hook(pairs)
        return result, end
    pairs = dict(pairs)
    if object_hook is not None:
        pairs = object_hook(pairs)
    return pairs, end


def JSONArray(decoder, s, end):
    _ws = WHITESPACE_STR
    values = []
    nextchar = s[end:end + 1]
    if nextchar in _ws:
        end = _space(s, end + 1)
        nextchar = s[end:end + 1]
    # Look-ahead for trivial empty array
    if nextchar == ']':
        return values, end + 1
    while True:
        try:
            value, end = _scan_once(decoder, s, end)
        except StopIteration as err:
            raise JSONDecodeError("Expecting value", s, err.value) from None
        values.append(value)
        nextchar = s[end:end + 1]
        if nextchar in _ws:
            end = _space(s, end + 1)
            nextchar = s[end:end + 1]
        end += 1
        if nextchar == ']':
            break
        elif nextchar != ',':
            raise JSONDecodeError("Expecting ',' delimiter", s, end - 1)
        comma_idx = end - 1
        try:
            if s[end] in _ws:
                end += 1
                if s[end] in _ws:
                    end = _space(s, end + 1)
            nextchar = s[end:end + 1]
        except IndexError:
            pass
        if nextchar == ']':
            raise JSONDecodeError("Illegal trailing comma before end of array", s, comma_idx)

    return values, end


def _number(s, idx):
    """NUMBER_RE.match(s, idx): the end of the number at idx and whether it has a fraction or an
    exponent, or None."""
    size = len(s)
    digits = "0123456789"
    pos = idx
    if s[pos:pos + 1] == "-":
        pos += 1
    if pos >= size or s[pos] not in digits:
        return None
    if s[pos] == "0":
        pos += 1
    else:
        while pos < size and s[pos] in digits:
            pos += 1
    real = False
    if s[pos:pos + 1] == "." and pos + 1 < size and s[pos + 1] in digits:
        real = True
        pos += 1
        while pos < size and s[pos] in digits:
            pos += 1
    if pos < size and s[pos] in "eE":
        at = pos + 1
        if at < size and s[at] in "+-":
            at += 1
        if at < size and s[at] in digits:
            real = True
            while at < size and s[at] in digits:
                at += 1
            pos = at
    return pos, real


def _scan_once(decoder, string, idx):
    if idx < 0:
        raise ValueError("idx cannot be negative")
    nextchar = string[idx:idx + 1]
    if not nextchar:
        raise StopIteration(idx)

    if nextchar == '"':
        return scanstring(string, idx + 1, decoder.strict)
    elif nextchar == '{':
        return JSONObject(decoder, string, idx + 1)
    elif nextchar == '[':
        return JSONArray(decoder, string, idx + 1)
    elif nextchar == 'n' and string[idx:idx + 4] == 'null':
        return None, idx + 4
    elif nextchar == 't' and string[idx:idx + 4] == 'true':
        return True, idx + 4
    elif nextchar == 'f' and string[idx:idx + 5] == 'false':
        return False, idx + 5

    m = _number(string, idx)
    if m is not None:
        end, real = m
        text = string[idx:end]
        if real:
            return decoder.parse_float(text), end
        return decoder.parse_int(text), end
    elif nextchar == 'N' and string[idx:idx + 3] == 'NaN':
        return decoder.parse_constant('NaN'), idx + 3
    elif nextchar == 'I' and string[idx:idx + 8] == 'Infinity':
        return decoder.parse_constant('Infinity'), idx + 8
    elif nextchar == '-' and string[idx:idx + 9] == '-Infinity':
        return decoder.parse_constant('-Infinity'), idx + 9
    else:
        raise StopIteration(idx)


class JSONDecoder:
    """Simple JSON <https://json.org> decoder

    Performs the following translations in decoding by default:

    +---------------+-------------------+
    | JSON          | Python            |
    +===============+===================+
    | object        | dict              |
    +---------------+-------------------+
    | array         | list              |
    +---------------+-------------------+
    | string        | str               |
    +---------------+-------------------+
    | number (int)  | int               |
    +---------------+-------------------+
    | number (real) | float             |
    +---------------+-------------------+
    | true          | True              |
    +---------------+-------------------+
    | false         | False             |
    +---------------+-------------------+
    | null          | None              |
    +---------------+-------------------+

    It also understands ``NaN``, ``Infinity``, and ``-Infinity`` as
    their corresponding ``float`` values, which is outside the JSON spec.

    """

    def __init__(self, *, object_hook: Any = None, parse_float: Any = None,
                 parse_int: Any = None, parse_constant: Any = None, strict: bool = True,
                 object_pairs_hook: Any = None) -> None:
        """``object_hook``, if specified, will be called with the result
        of every JSON object decoded and its return value will be used in
        place of the given ``dict``.  This can be used to provide custom
        deserializations (e.g. to support JSON-RPC class hinting).

        ``object_pairs_hook``, if specified will be called with the result
        of every JSON object decoded with an ordered list of pairs.  The
        return value of ``object_pairs_hook`` will be used instead of the
        ``dict``.  This feature can be used to implement custom decoders.
        If ``object_hook`` is also defined, the ``object_pairs_hook`` takes
        priority.

        ``parse_float``, if specified, will be called with the string
        of every JSON float to be decoded. By default this is equivalent to
        float(num_str). This can be used to use another datatype or parser
        for JSON floats (e.g. decimal.Decimal).

        ``parse_int``, if specified, will be called with the string
        of every JSON int to be decoded. By default this is equivalent to
        int(num_str). This can be used to use another datatype or parser
        for JSON integers (e.g. float).

        ``parse_constant``, if specified, will be called with one of the
        following strings: -Infinity, Infinity, NaN.
        This can be used to raise an exception if invalid JSON numbers
        are encountered.

        If ``strict`` is false (true is the default), then control
        characters will be allowed inside strings.  Control characters in
        this context are those with character codes in the 0-31 range,
        including ``'\\t'`` (tab), ``'\\n'``, ``'\\r'`` and ``'\\0'``.
        """
        self.object_hook = object_hook
        self.parse_float = parse_float or float
        self.parse_int = parse_int or int
        self.parse_constant = parse_constant or _CONSTANTS.__getitem__
        self.strict = strict
        self.object_pairs_hook = object_pairs_hook
        self.memo = {}   # (always empty between calls, as CPython's: json._scan keeps the keys)
        # no hook: json._scan reads the document
        self._snk_plain: bool = not (object_hook or parse_float or parse_int or parse_constant or object_pairs_hook)

    def decode(self, s: str) -> Any:
        """Return the Python representation of ``s`` (a ``str`` instance
        containing a JSON document).

        """
        if self._snk_plain:
            scanner = Scanner(s, self.strict)
            try:
                obj = scanner.value(scanner.space(0))
            except ScanError as e:
                raise JSONDecodeError(e.msg or "Expecting value", s, scanner.place(e.pos)) from None
            stop = scanner.space(scanner.end)
            if stop != scanner.size:
                raise JSONDecodeError("Extra data", s, scanner.place(stop))
            return obj
        obj, end = self.raw_decode(s, idx=_space(s, 0))
        end = _space(s, end)
        if end != len(s):
            raise JSONDecodeError("Extra data", s, end)
        return obj

    def scan_once(self, s, idx):
        if not self._snk_plain:
            return _scan_once(self, s, idx)
        if idx < 0:
            raise ValueError("idx cannot be negative")
        scanner = Scanner(s, self.strict)
        try:
            obj = scanner.value(scanner.byte_at(idx))
        except ScanError as e:
            if not e.msg:
                raise StopIteration(scanner.place(e.pos)) from None
            raise JSONDecodeError(e.msg, s, scanner.place(e.pos)) from None
        return obj, scanner.place(scanner.end)

    def raw_decode(self, s: str, idx: int = 0) -> tuple[Any, int]:
        """Decode a JSON document from ``s`` (a ``str`` beginning with
        a JSON document) and return a 2-tuple of the Python
        representation and the index in ``s`` where the document ended.

        This can be used to decode a JSON document from a string that may
        have extraneous data at the end.

        """
        try:
            obj, end = self.scan_once(s, idx)
        except StopIteration as err:
            raise JSONDecodeError("Expecting value", s, err.value) from None
        return obj, end
