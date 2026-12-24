# SPDX-License-Identifier: MIT AND PSF-2.0
"""Internal support module for re: the symbols the parser, the compiler and the engine share.

The numbers are CPython 3.14's, so the code a pattern becomes is CPython's word for word
(docs/design/re.md).

Adapted from CPython 3.14's Lib/re/_constants.py and Modules/_sre/sre_constants.h.
Copyright (c) 1998-2001 by Secret Labs AB. All rights reserved.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Of the
SRE library CPython says: This version of the SRE library can be redistributed under CNRI's
Python 1.6 license. For any other use, please contact Secret Labs AB (info@pythonware.com).
Portions of this engine have been developed in cooperation with CNRI. Hewlett-Packard provided
funding for 1.6 integration and other work.
Changes: plain ints written out, with lists of their names, instead of named int objects made
from a list; functions instead of the replacement dicts.
"""

from typing import Final

# (the largest count of a repeat, which stands for none; the most groups)
MAXREPEAT: Final = 4294967295
MAXGROUPS: Final = 1073741823
MAXCODE: Final = 4294967295   # the largest word of the code


class PatternError(Exception):
    """Exception raised for invalid regular expressions.

    Attributes:

        msg: The unformatted error message
        pattern: The regular expression pattern
        pos: The index in the pattern where compilation failed (may be None)
        lineno: The line corresponding to pos (may be None)
        colno: The column corresponding to pos (may be None)
    """

    def __init__(self, msg: str, pattern: str | bytes | None = None, pos: int | None = None) -> None:
        self.msg = msg
        self.pattern: str | bytes | None = pattern
        self.pos = pos
        self.lineno: int | None = None
        self.colno: int | None = None
        if pattern is not None and pos is not None:
            msg = f"{msg} at position {pos}"
            text = pattern if isinstance(pattern, str) else pattern.decode("latin-1")
            lineno = text.count("\n", 0, pos) + 1
            colno = pos - text.rfind("\n", 0, pos)
            self.lineno = lineno
            self.colno = colno
            if "\n" in text:
                msg = f"{msg} (line {lineno}, column {colno})"
        super().__init__(msg)


# operators (failure=0 success=1: just because it looks better that way)
FAILURE: Final = 0
SUCCESS: Final = 1
ANY: Final = 2
ANY_ALL: Final = 3
ASSERT: Final = 4
ASSERT_NOT: Final = 5
AT: Final = 6
BRANCH: Final = 7
CATEGORY: Final = 8
CHARSET: Final = 9
BIGCHARSET: Final = 10
GROUPREF: Final = 11
GROUPREF_EXISTS: Final = 12
IN: Final = 13
INFO: Final = 14
JUMP: Final = 15
LITERAL: Final = 16
MARK: Final = 17
MAX_UNTIL: Final = 18
MIN_UNTIL: Final = 19
NOT_LITERAL: Final = 20
NEGATE: Final = 21
RANGE: Final = 22
REPEAT: Final = 23
REPEAT_ONE: Final = 24
SUBPATTERN: Final = 25
MIN_REPEAT_ONE: Final = 26
ATOMIC_GROUP: Final = 27
POSSESSIVE_REPEAT: Final = 28
POSSESSIVE_REPEAT_ONE: Final = 29
GROUPREF_IGNORE: Final = 30
IN_IGNORE: Final = 31
LITERAL_IGNORE: Final = 32
NOT_LITERAL_IGNORE: Final = 33
GROUPREF_LOC_IGNORE: Final = 34
IN_LOC_IGNORE: Final = 35
LITERAL_LOC_IGNORE: Final = 36
NOT_LITERAL_LOC_IGNORE: Final = 37
GROUPREF_UNI_IGNORE: Final = 38
IN_UNI_IGNORE: Final = 39
LITERAL_UNI_IGNORE: Final = 40
NOT_LITERAL_UNI_IGNORE: Final = 41
RANGE_UNI_IGNORE: Final = 42

# operators of the parser's output that are not in the code
MIN_REPEAT: Final = 43
MAX_REPEAT: Final = 44

# positions
AT_BEGINNING: Final = 0
AT_BEGINNING_LINE: Final = 1
AT_BEGINNING_STRING: Final = 2
AT_BOUNDARY: Final = 3
AT_NON_BOUNDARY: Final = 4
AT_END: Final = 5
AT_END_LINE: Final = 6
AT_END_STRING: Final = 7
AT_LOC_BOUNDARY: Final = 8
AT_LOC_NON_BOUNDARY: Final = 9
AT_UNI_BOUNDARY: Final = 10
AT_UNI_NON_BOUNDARY: Final = 11

# categories
CATEGORY_DIGIT: Final = 0
CATEGORY_NOT_DIGIT: Final = 1
CATEGORY_SPACE: Final = 2
CATEGORY_NOT_SPACE: Final = 3
CATEGORY_WORD: Final = 4
CATEGORY_NOT_WORD: Final = 5
CATEGORY_LINEBREAK: Final = 6
CATEGORY_NOT_LINEBREAK: Final = 7
CATEGORY_LOC_WORD: Final = 8
CATEGORY_LOC_NOT_WORD: Final = 9
CATEGORY_UNI_DIGIT: Final = 10
CATEGORY_UNI_NOT_DIGIT: Final = 11
CATEGORY_UNI_SPACE: Final = 12
CATEGORY_UNI_NOT_SPACE: Final = 13
CATEGORY_UNI_WORD: Final = 14
CATEGORY_UNI_NOT_WORD: Final = 15
CATEGORY_UNI_LINEBREAK: Final = 16
CATEGORY_UNI_NOT_LINEBREAK: Final = 17

# flags
SRE_FLAG_IGNORECASE: Final = 2
SRE_FLAG_LOCALE: Final = 4
SRE_FLAG_MULTILINE: Final = 8
SRE_FLAG_DOTALL: Final = 16
SRE_FLAG_UNICODE: Final = 32
SRE_FLAG_VERBOSE: Final = 64
SRE_FLAG_DEBUG: Final = 128
SRE_FLAG_ASCII: Final = 256

# flags for the INFO primitive
SRE_INFO_PREFIX: Final = 1   # has a prefix
SRE_INFO_LITERAL: Final = 2   # the entire pattern is literal (given by the prefix)
SRE_INFO_CHARSET: Final = 4   # the pattern starts with a character from a given set


def opnames() -> list[str]:
    return ["FAILURE", "SUCCESS", "ANY", "ANY_ALL", "ASSERT", "ASSERT_NOT", "AT", "BRANCH",
            "CATEGORY", "CHARSET", "BIGCHARSET", "GROUPREF", "GROUPREF_EXISTS", "IN", "INFO",
            "JUMP", "LITERAL", "MARK", "MAX_UNTIL", "MIN_UNTIL", "NOT_LITERAL", "NEGATE",
            "RANGE", "REPEAT", "REPEAT_ONE", "SUBPATTERN", "MIN_REPEAT_ONE", "ATOMIC_GROUP",
            "POSSESSIVE_REPEAT", "POSSESSIVE_REPEAT_ONE", "GROUPREF_IGNORE", "IN_IGNORE",
            "LITERAL_IGNORE", "NOT_LITERAL_IGNORE", "GROUPREF_LOC_IGNORE", "IN_LOC_IGNORE",
            "LITERAL_LOC_IGNORE", "NOT_LITERAL_LOC_IGNORE", "GROUPREF_UNI_IGNORE",
            "IN_UNI_IGNORE", "LITERAL_UNI_IGNORE", "NOT_LITERAL_UNI_IGNORE", "RANGE_UNI_IGNORE",
            "MIN_REPEAT", "MAX_REPEAT"]


def atnames() -> list[str]:
    return ["AT_BEGINNING", "AT_BEGINNING_LINE", "AT_BEGINNING_STRING", "AT_BOUNDARY",
            "AT_NON_BOUNDARY", "AT_END", "AT_END_LINE", "AT_END_STRING", "AT_LOC_BOUNDARY",
            "AT_LOC_NON_BOUNDARY", "AT_UNI_BOUNDARY", "AT_UNI_NON_BOUNDARY"]


def chnames() -> list[str]:
    return ["CATEGORY_DIGIT", "CATEGORY_NOT_DIGIT", "CATEGORY_SPACE", "CATEGORY_NOT_SPACE",
            "CATEGORY_WORD", "CATEGORY_NOT_WORD", "CATEGORY_LINEBREAK", "CATEGORY_NOT_LINEBREAK",
            "CATEGORY_LOC_WORD", "CATEGORY_LOC_NOT_WORD", "CATEGORY_UNI_DIGIT",
            "CATEGORY_UNI_NOT_DIGIT", "CATEGORY_UNI_SPACE", "CATEGORY_UNI_NOT_SPACE",
            "CATEGORY_UNI_WORD", "CATEGORY_UNI_NOT_WORD", "CATEGORY_UNI_LINEBREAK",
            "CATEGORY_UNI_NOT_LINEBREAK"]


# replacement operations for "ignore case" mode

def op_ignore(op: int) -> int:
    return LITERAL_IGNORE if op == LITERAL else NOT_LITERAL_IGNORE


def op_locale_ignore(op: int) -> int:
    return LITERAL_LOC_IGNORE if op == LITERAL else NOT_LITERAL_LOC_IGNORE


def op_unicode_ignore(op: int) -> int:
    return LITERAL_UNI_IGNORE if op == LITERAL else NOT_LITERAL_UNI_IGNORE


def at_multiline(at: int) -> int:
    if at == AT_BEGINNING:
        return AT_BEGINNING_LINE
    if at == AT_END:
        return AT_END_LINE
    return at


def at_locale(at: int) -> int:
    if at == AT_BOUNDARY:
        return AT_LOC_BOUNDARY
    if at == AT_NON_BOUNDARY:
        return AT_LOC_NON_BOUNDARY
    return at


def at_unicode(at: int) -> int:
    if at == AT_BOUNDARY:
        return AT_UNI_BOUNDARY
    if at == AT_NON_BOUNDARY:
        return AT_UNI_NON_BOUNDARY
    return at


def ch_locale(ch: int) -> int:
    if ch == CATEGORY_WORD:
        return CATEGORY_LOC_WORD
    if ch == CATEGORY_NOT_WORD:
        return CATEGORY_LOC_NOT_WORD
    return ch


def ch_unicode(ch: int) -> int:
    # the first eight have their Unicode twins in the same order
    return CATEGORY_UNI_DIGIT + ch if ch < CATEGORY_LOC_WORD else ch


def ch_negate(ch: int) -> int:
    # each category is followed by its negation
    return ch + 1 if ch % 2 == 0 else ch - 1
