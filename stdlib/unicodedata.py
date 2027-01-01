# SPDX-License-Identifier: MIT AND PSF-2.0
"""This module provides access to the Unicode Character Database which
defines character properties for all Unicode characters. The data in
this database is based on the UnicodeData.txt file version
16.0.0 which is publicly available from the Unicode website.

The module uses the same names and symbols as defined by the
UnicodeData File Format 16.0.0.

Snakehead: the tables are CPython's answers (tools/unicodedata_tables.py), and a program has those that it asks for. Not there: ucd_3_2_0
and UCD.

The behaviour, the messages and the docstrings are CPython 3.14's Modules/unicodedata.c. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: in Python, over tables of another form; names are found in the text of all names.
"""

from typing import Any, Final, overload

import snakehead_unicode_data as _data
import snakehead_unicode_names as _names

__all__ = ["bidirectional", "category", "combining", "decimal", "decomposition", "digit", "east_asian_width",
           "is_normalized", "lookup", "mirrored", "name", "normalize", "numeric", "unidata_version"]

unidata_version: Final = _data.VERSION


class _Missing:
    """No default given"""


_missing: Final = _Missing()


# -- the tables -------------------------------------------------------------------------------------------


def _digit(table: str, i: int) -> int:
    """The number of a character of the tables (base 90, tools/unicodedata_tables.py)"""
    c = ord(table[i])
    return c - 35 if c < 92 else c - 36


def _number(table: str, i: int, width: int) -> int:
    n = 0
    for k in range(i, i + width):
        n = n * 90 + _digit(table, k)
    return n


def _place(c: int) -> int:
    """Where the tables of pages have c: those that are not listed are as another one is"""
    if c < 0x32400:
        return c
    if 0xE0000 <= c < 0xE0200:
        return c - 0xE0000 + 0x32400
    if c & 0xFFFE == 0xFFFE:
        return 0x1FFFE
    if c >= 0xF0000:
        return 0xE000
    return 0x323FD if c < 0x40000 else 0x1FFFD


def _value(at: str, pages: str, c: int) -> int:
    p = _place(c)
    return _digit(pages, _number(at, (p >> 7) * 2, 2) * 128 + (p & 127))


def _one(function: str, chr: str) -> int:
    if len(chr) != 1:
        raise TypeError(f"{function} must be a unicode character, not a string of length {len(chr)}")
    return ord(chr)


_categories: Final = _data.CATEGORY_VALUES.split(" ")
_directions: Final = _data.BIDIRECTIONAL_VALUES.split(" ")
_classes: Final = [int(x) for x in _data.COMBINING_VALUES.split(" ")]
_widths: Final = _data.WIDTH_VALUES.split(" ")


def category(chr: str, /) -> str:
    """Returns the general category assigned to the character chr as string."""
    return _categories[_value(_data.CATEGORY_AT, _data.CATEGORY, _one("category(): argument", chr))]


def bidirectional(chr: str, /) -> str:
    """Returns the bidirectional class assigned to the character chr as string.

    If no such value is defined, an empty string is returned."""
    return _directions[_value(_data.BIDIRECTIONAL_AT, _data.BIDIRECTIONAL, _one("bidirectional(): argument", chr))]


def _combining(c: int) -> int:
    return 0 if c < 0x300 else _classes[_value(_data.COMBINING_AT, _data.COMBINING, c)]


def combining(chr: str, /) -> int:
    """Returns the canonical combining class assigned to the character chr as integer.

    Returns 0 if no combining class is defined."""
    return _combining(_one("combining(): argument", chr))


def mirrored(chr: str, /) -> int:
    """Returns the mirrored property assigned to the character chr as integer.

    Returns 1 if the character has been identified as a "mirrored"
    character in bidirectional text, 0 otherwise."""
    return _value(_data.MIRRORED_AT, _data.MIRRORED, _one("mirrored(): argument", chr))


def east_asian_width(chr: str, /) -> str:
    """Returns the east asian width assigned to the character chr as string."""
    return _widths[_value(_data.WIDTH_AT, _data.WIDTH, _one("east_asian_width(): argument", chr))]


# -- numbers ----------------------------------------------------------------------------------------------


def _runs(table: str) -> dict[int, float]:
    found: dict[int, float] = {}
    for run in table.split(" "):
        start, count, value = run.split(",")
        above, _, below = value.partition("/")
        n, d = int(above), int(below) if below else 1
        first = int(start, 16)
        for k in range(int(count)):
            found[first + k] = (n + k * d) / d
    return found


_numerics: dict[int, float] = {}
_digits: dict[int, float] = {}


def _numeric(c: int) -> float | None:
    if not _numerics:
        _numerics.update(_runs(_data.NUMERIC))
    return _numerics.get(c)


def _digit_value(c: int) -> float | None:
    if not _digits:
        _digits.update(_runs(_data.DIGIT))
    return _digits.get(c)


@overload
def decimal(chr: str, /) -> int: ...
@overload
def decimal(chr: str, default: int, /) -> int: ...
@overload
def decimal(chr: str, default: int | None, /) -> int | None: ...
@overload
def decimal(chr: str, default: Any, /) -> Any: ...
def decimal(chr: str, default: Any = _missing, /) -> Any:
    """Converts a Unicode character into its equivalent decimal value.

    Returns the decimal value assigned to the character chr as integer.
    If no such value is defined, default is returned, or, if not given,
    ValueError is raised."""
    _one("decimal(): argument 1", chr)
    if chr.isdecimal():
        return int(chr)
    if default is _missing:
        raise ValueError("not a decimal")
    return default


@overload
def digit(chr: str, /) -> int: ...
@overload
def digit(chr: str, default: int, /) -> int: ...
@overload
def digit(chr: str, default: int | None, /) -> int | None: ...
@overload
def digit(chr: str, default: Any, /) -> Any: ...
def digit(chr: str, default: Any = _missing, /) -> Any:
    """Converts a Unicode character into its equivalent digit value.

    Returns the digit value assigned to the character chr as integer.
    If no such value is defined, default is returned, or, if not given,
    ValueError is raised."""
    c = _one("digit(): argument 1", chr)
    if chr.isdecimal():
        return int(chr)
    found = _digit_value(c)
    if found is not None:
        return int(found)
    if default is _missing:
        raise ValueError("not a digit")
    return default


@overload
def numeric(chr: str, /) -> float: ...
@overload
def numeric(chr: str, default: float, /) -> float: ...
@overload
def numeric(chr: str, default: float | None, /) -> float | None: ...
@overload
def numeric(chr: str, default: Any, /) -> Any: ...
def numeric(chr: str, default: Any = _missing, /) -> Any:
    """Converts a Unicode character into its equivalent numeric value.

    Returns the numeric value assigned to the character chr as float.
    If no such value is defined, default is returned, or, if not given,
    ValueError is raised."""
    c = _one("numeric(): argument 1", chr)
    if chr.isdecimal():
        return float(int(chr))
    found = _numeric(c)
    if found is not None:
        return found
    if default is _missing:
        raise ValueError("not a numeric character")
    return default


# -- decompositions ---------------------------------------------------------------------------------------

# each character that has one: where it stands in DECOMPOSITIONS, behind the character's own number
_parts: dict[int, int] = {}
# the pairs that are composed again: first and second character, and the character
_pairs: dict[tuple[int, int], int] = {}


def _load() -> None:
    table = _data.DECOMPOSITIONS
    i = 0
    while i < len(table):
        c = _number(table, i, 3)
        count = _digit(table, i + 4)
        _parts[c] = i + 3
        if count == 2 and _digit(table, i + 3) == 0:
            _pairs[(_number(table, i + 5, 3), _number(table, i + 8, 3))] = c
        i += 5 + 3 * count


def _of(c: int) -> int:
    """Where c's decomposition is, or -1"""
    if c < 0xA0:
        return -1
    if not _parts:
        _load()
    return _parts.get(c, -1)


def decomposition(chr: str, /) -> str:
    """Returns the character decomposition mapping assigned to the character chr as string.

    An empty string is returned in case no such mapping is defined."""
    c = _one("decomposition(): argument", chr)
    if 0xAC00 <= c < 0xD7A4:
        s = c - 0xAC00
        tail = f" {0x11A7 + s % 28:04X}" if s % 28 != 0 else ""
        return f"{0x1100 + s // 588:04X} {0x1161 + s % 588 // 28:04X}{tail}"
    at = _of(c)
    if at < 0:
        return ""
    table = _data.DECOMPOSITIONS
    words = [f"{_number(table, at + 2 + 3 * k, 3):04X}" for k in range(_digit(table, at + 1))]
    tag = _data.TAGS.split(" ")[_digit(table, at)]
    return " ".join([tag] + words if tag else words)


def _expand(c: int, compatible: bool, out: list[int]) -> None:
    if 0xAC00 <= c < 0xD7A4:
        s = c - 0xAC00
        out.append(0x1100 + s // 588)
        out.append(0x1161 + s % 588 // 28)
        if s % 28 != 0:
            out.append(0x11A7 + s % 28)
        return
    at = _of(c)
    table = _data.DECOMPOSITIONS
    if at < 0 or (not compatible and _digit(table, at) > 1):
        out.append(c)
        return
    for k in range(_digit(table, at + 1)):
        _expand(_number(table, at + 2 + 3 * k, 3), compatible, out)


def _decomposed(text: str, compatible: bool) -> list[int]:
    out: list[int] = []
    for ch in text:
        _expand(ord(ch), compatible, out)
    # the marks behind a character in the order of their classes
    i = 0
    while i < len(out):
        if _combining(out[i]) == 0:
            i += 1
            continue
        k = i + 1
        while k < len(out) and _combining(out[k]) != 0:
            k += 1
        if k - i > 1:
            out[i:k] = sorted(out[i:k], key=_combining)
        i = k
    return out


def _composed(xs: list[int]) -> list[int]:
    out: list[int] = []
    last = -1   # where the last starter is in out, or -1
    before = 0   # the class of what is behind it
    for c in xs:
        here = _combining(c)
        if last >= 0 and (before < here or before == 0 and last == len(out) - 1):
            a = out[last]
            made = -1
            if 0x1100 <= a < 0x1113 and 0x1161 <= c < 0x1176:
                made = 0xAC00 + ((a - 0x1100) * 21 + c - 0x1161) * 28
            elif 0xAC00 <= a < 0xD7A4 and (a - 0xAC00) % 28 == 0 and 0x11A7 < c < 0x11C3:
                made = a + c - 0x11A7
            else:
                made = _pairs.get((a, c), -1)
            if made >= 0:
                out[last] = made
                continue
        if here == 0:
            last = len(out)
        before = here
        out.append(c)
    return out


def _normalized(form: str, unistr: str) -> str:
    if form not in ("NFC", "NFD", "NFKC", "NFKD"):
        raise ValueError("invalid normalization form")
    if unistr.isascii():
        return unistr
    if not _parts:
        _load()
    out = _decomposed(unistr, form in ("NFKC", "NFKD"))
    return "".join([chr(c) for c in (out if form in ("NFD", "NFKD") else _composed(out))])


def normalize(form: str, unistr: str, /) -> str:
    """Return the normal form 'form' for the Unicode string unistr.

    Valid values for form are 'NFC', 'NFKC', 'NFD', and 'NFKD'."""
    return unistr if unistr == "" else _normalized(form, unistr)


def is_normalized(form: str, unistr: str, /) -> bool:
    """Return whether the Unicode string unistr is in the normal form 'form'.

    Valid values for form are 'NFC', 'NFKC', 'NFD', and 'NFKD'."""
    return True if unistr == "" else _normalized(form, unistr) == unistr


# -- names ------------------------------------------------------------------------------------------------

_LEADS: Final = ["G", "GG", "N", "D", "DD", "R", "M", "B", "BB", "S", "SS", "", "J", "JJ", "C", "K", "T", "P", "H"]
_VOWELS: Final = ["A", "AE", "YA", "YAE", "EO", "E", "YEO", "YE", "O", "WA", "WAE", "OE", "YO", "U", "WEO", "WE", "WI", "YU", "EU", "YI", "I"]
_TAILS: Final = ["", "G", "GG", "GS", "N", "NJ", "NH", "D", "L", "LG", "LM", "LB", "LS", "LT", "LP", "LH", "M", "B", "BS", "S", "SS",
                 "NG", "J", "C", "K", "T", "P", "H"]
_words: list[str] = []


def _ranges() -> list[tuple[int, int, str]]:
    found: list[tuple[int, int, str]] = []
    for r in _names.RANGES.split(";")[:-1]:
        first, last, prefix = r.split(",")
        found.append((int(first, 16), int(last, 16), prefix))
    return found


def _name(c: int) -> str:
    if 0xAC00 <= c < 0xD7A4:
        s = c - 0xAC00
        return "HANGUL SYLLABLE " + _LEADS[s // 588] + _VOWELS[s % 588 // 28] + _TAILS[s % 28]
    page = (c >> 6) * 4
    at = _number(_names.PAGES_AT, page, 4) if page < len(_names.PAGES_AT) else 0
    if at > 0:
        text = _names.PAGES
        i = at - 1
        for _ in range(c & 63):
            i = text.index(" ", i) + 1
        if text[i] != " ":
            if not _words:
                _words.extend(_names.WORDS.split(" "))
            said: list[str] = []
            while text[i] != " ":
                first = _digit(text, i)
                if first < 40:
                    said.append(_words[first])
                    i += 1
                elif first < 85:
                    said.append(_words[40 + (first - 40) * 90 + _digit(text, i + 1)])
                    i += 2
                else:
                    said.append(_words[4090 + (first - 85) * 8100 + _number(text, i + 1, 2)])
                    i += 3
            return " ".join(said)
    for a, b, prefix in _ranges():
        if a <= c <= b:
            return f"{prefix}{c:04X}"
    return ""


@overload
def name(chr: str, /) -> str: ...
@overload
def name(chr: str, default: str, /) -> str: ...
@overload
def name(chr: str, default: str | None, /) -> str | None: ...
@overload
def name(chr: str, default: Any, /) -> Any: ...
def name(chr: str, default: Any = _missing, /) -> Any:
    """Returns the name assigned to the character chr as a string.

    If no name is defined, default is returned, or, if not given,
    ValueError is raised."""
    found = _name(_one("name(): argument 1", chr))
    if found:
        return found
    if default is _missing:
        raise ValueError("no such name")
    return default


_numbers: dict[str, int] = {}


def _spelled(i: int) -> str:
    """The digits of a word in PAGES"""
    digits = _data.DIGITS
    if i < 40:
        return digits[i]
    i -= 40
    if i < 4050:
        return digits[40 + i // 90] + digits[i % 90]
    i -= 4050
    return digits[85 + i // 8100] + digits[i % 8100 // 90] + digits[i % 90]


def _hangul(syllable: str) -> int:
    """The syllable of a name: each part the longest that fits"""
    lead = -1
    for i in range(len(_LEADS)):
        if syllable.startswith(_LEADS[i]) and (lead < 0 or len(_LEADS[i]) > len(_LEADS[lead])):
            lead = i
    syllable = syllable[len(_LEADS[lead]) :]
    vowel = -1
    for i in range(len(_VOWELS)):
        if syllable.startswith(_VOWELS[i]) and (vowel < 0 or len(_VOWELS[i]) > len(_VOWELS[vowel])):
            vowel = i
    if vowel < 0 or syllable[len(_VOWELS[vowel]) :] not in _TAILS:
        return -1
    return 0xAC00 + (lead * 21 + vowel) * 28 + _TAILS.index(syllable[len(_VOWELS[vowel]) :])


def _find(name: str) -> str | None:
    if name.startswith("HANGUL SYLLABLE "):
        c = _hangul(name[16:])
        if c >= 0:
            return chr(c)
    for a, b, prefix in _ranges():
        if name.startswith(prefix):
            digits = name[len(prefix) :]
            if digits and all(d in "0123456789ABCDEF" for d in digits) and a <= int(digits, 16) <= b and f"{int(digits, 16):04X}" == digits:
                return chr(int(digits, 16))
    if not _numbers:
        for i, word in enumerate(_names.WORDS.split(" ")):
            _numbers[word] = i
    spelled = ""
    for word in name.split(" "):
        k = _numbers.get(word, -1)
        if k < 0:
            spelled = ""
            break
        spelled += _spelled(k)
    if spelled:
        text = _names.PAGES
        at = 0 if text.startswith(spelled + " ") else text.find(" " + spelled + " ") + 1
        if at > 0 or text.startswith(spelled + " "):
            # the last page that starts before it, and how many names stand in it before this one
            page = -1
            start = 0
            for p in range(len(_names.PAGES_AT) // 4):
                here = _number(_names.PAGES_AT, p * 4, 4)
                if here > 0:
                    if here - 1 > at:
                        break
                    page, start = p, here - 1
            return chr(page * 64 + text.count(" ", start, at))
    i = 0 if _names.OTHERS.startswith(name + "=") else _names.OTHERS.find(";" + name + "=")
    if i < 0 or "=" in name:
        return None
    i = _names.OTHERS.index("=", i) + 1
    end = _names.OTHERS.find(";", i)
    return "".join([chr(int(x, 16)) for x in _names.OTHERS[i : end if end >= 0 else len(_names.OTHERS)].split(" ")])


def lookup(name: str, /) -> str:
    """Look up character by name.

    If a character with the given name is found, return the
    corresponding character.  If not found, KeyError is raised."""
    if len(name) > 256:
        raise KeyError("name too long")
    found = _find(name.upper())
    if found is None:
        raise KeyError(f"undefined character name '{name}'")
    return found
