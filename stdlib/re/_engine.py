# SPDX-License-Identifier: MIT AND PSF-2.0
"""Internal support module for re: the matching engine (docs/design/re.md).

A pattern's code (_compiler.make_code) is linked into nodes, one object for each instruction, and
the matcher walks them. A place in the text is a byte offset in the object that holds it: a str is
UTF-8, and is walked as that.

Adapted from CPython 3.14's Modules/_sre/sre_lib.h (at, charset, count, match, search).
Copyright (c) 1997-2001 by Secret Labs AB. All rights reserved.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Of the
SRE library CPython says: This version of the SRE library can be redistributed under CNRI's
Python 1.6 license. For any other use, please contact Secret Labs AB (info@pythonware.com).
Portions of this engine have been developed in cooperation with CNRI. Hewlett-Packard provided
funding for 1.6 integration and other work.
Changes: written in Snakehead; the code linked into nodes, literals in a row as one, every set of
one character as a table of 256 bytes and a test for the characters past it; contexts as a chain of
objects that hold what the instruction that waits needs; places as byte offsets of UTF-8; a repeat
of one character goes back to the place where its least count ends; the first bytes a match can
have are found for more patterns, for the search and for alternatives.
"""
# mypy: disable-error-code="empty-body"

from typing import Any, Final

from snakehead.pragma import cpp
from snakehead.types import i64

from ._constants import *


# -- the runtime's part (runtime/include/snakehead/re.hpp) ------------------------------------------

@cpp("snakehead::re::text_of_str", raises=False, pure=True, allocates=None)
def text_of_str(s: str, /) -> Any: ...


@cpp("snakehead::re::text_of_bytes", raises=False, pure=True, allocates=None)
def text_of_bytes(s: bytes, /) -> Any: ...


@cpp("snakehead::re::str_start", raises=False, pure=True, allocates=None)
def str_start() -> i64: ...


@cpp("snakehead::re::bytes_start", raises=False, pure=True, allocates=None)
def bytes_start() -> i64: ...


@cpp("snakehead::re::load", raises=False, pure=True, allocates=None)
def _load(t: Any, at: i64, /) -> i64: ...


@cpp("snakehead::re::code_at", raises=False, pure=True, allocates=None)
def _code_at(t: Any, at: i64, /) -> i64: ...


@cpp("snakehead::re::after", raises=False, pure=True, allocates=None)
def _after(t: Any, at: i64, /) -> i64: ...


@cpp("snakehead::re::before", raises=False, pure=True, allocates=None)
def _before(t: Any, at: i64, /) -> i64: ...


@cpp("snakehead::re::flag", raises=False, pure=True, allocates=None)
def _flag(table: bytes, c: i64, /) -> bool: ...


@cpp("snakehead::re::span", raises=False, pure=True, allocates=None)
def _span(t: Any, at: i64, end: i64, table: bytes, /) -> i64: ...


@cpp("snakehead::re::skip", raises=False, pure=True, allocates=None)
def _skip(t: Any, at: i64, end: i64, table: bytes, /) -> i64: ...


@cpp("snakehead::re::find_byte", raises=False, pure=True, allocates=None)
def _find_byte(t: Any, at: i64, end: i64, b: i64, /) -> i64: ...


@cpp("snakehead::re::rfind_byte", raises=False, pure=True, allocates=None)
def _rfind_byte(t: Any, start: i64, at: i64, b: i64, /) -> i64: ...


@cpp("snakehead::re::has_at", raises=False, pure=True, allocates=None)
def _has_at(t: Any, at: i64, end: i64, part: bytes, /) -> bool: ...


@cpp("snakehead::re::find_part", raises=False, pure=True, allocates=None)
def _find_part(t: Any, at: i64, end: i64, part: bytes, /) -> i64: ...


@cpp("snakehead::re::find_heads", raises=False, pure=True, allocates=None)
def _find_heads(t: Any, at: i64, end: i64, masks: bytes, places: i64, /) -> i64: ...


@cpp("snakehead::re::same_bytes", raises=False, pure=True, allocates=None)
def _same_bytes(t: Any, a: i64, b: i64, n: i64, /) -> bool: ...


@cpp("snakehead::re::in_category", raises=False, pure=True, allocates=None)
def _in_category(category: i64, c: i64, /) -> bool: ...


@cpp("snakehead::re::poll", allocates=None)
def _poll() -> None: ...


@cpp("snakehead::re::offset_of_index", raises=False, pure=True, allocates=None)
def offset_of_index(s: str, index: i64, /) -> i64: ...


@cpp("snakehead::re::index_of_offset", raises=False, pure=True, allocates=None)
def index_of_offset(s: str, offset: i64, /) -> i64: ...


@cpp("snakehead::re::part_of", raises=False, allocates="allocates a str")
def part_of(s: str, a: i64, b: i64, /) -> str: ...


@cpp("snakehead::re::str_size", raises=False, pure=True, allocates=None)
def str_size(s: str, /) -> i64: ...


@cpp("snakehead::re::lower_char", raises=False, pure=True, allocates=None)
def _lower_unicode(c: i64, /) -> i64: ...


@cpp("snakehead::re::upper_char", raises=False, pure=True, allocates=None)
def _upper_unicode(c: i64, /) -> i64: ...


# -- the nodes --------------------------------------------------------------------------------------

# One character or more
_BYTE: Final = 0       # the byte arg
_TEXT: Final = 1       # the bytes text, size of them
_SET: Final = 2        # a character of a set
_ALL: Final = 3        # any character
# The rest are the code's instructions
_SUCCESS: Final = 4
_MARK: Final = 5       # arg: the mark
_AT: Final = 6         # arg: the position's code
_REPEAT_ONE: Final = 7           # lo, hi, sub: one character's node
_MIN_REPEAT_ONE: Final = 8
_POSSESSIVE_REPEAT_ONE: Final = 9
_BRANCH: Final = 10    # alts: a node for each alternative, which goes on at its next
_REPEAT: Final = 11    # lo, hi, sub: the body; its next is the UNTIL
_MAX_UNTIL: Final = 12
_MIN_UNTIL: Final = 13
_POSSESSIVE_REPEAT: Final = 14   # lo, hi, sub: the body, which ends in SUCCESS
_ATOMIC_GROUP: Final = 15        # sub
_GROUPREF: Final = 16  # arg: the first mark of the group; fold
_GROUPREF_EXISTS: Final = 17     # arg: the first mark; alts: yes, no
_ASSERT: Final = 18    # arg: how many characters behind; sub; lo: 1 where sub is one character or a text
_ASSERT_NOT: Final = 19
_FAILURE: Final = 20
_ALT: Final = 21       # an alternative's head: arg: its first byte, or -1; table: its first bytes

# A set past the table: what characters that are not ASCII do
_HIGH_NONE: Final = 0
_HIGH_ALL: Final = 1
_HIGH_ASK: Final = 2

# The most characters of a repeat of one character that has no limit
_NO_LIMIT: Final = 4611686018427387904

# How a character is folded before it is looked up
_FOLD_NONE: Final = 0
_FOLD_ASCII: Final = 1
_FOLD_UNICODE: Final = 2
_FOLD_LOCALE: Final = 3


class _Node:
    def __init__(self, op: i64) -> None:
        self.op: i64 = op
        self.arg: i64 = i64(0)
        self.nxt: _Node = self
        self.sub: _Node = self
        self.lo: i64 = i64(0)
        self.hi: i64 = i64(0)
        self.size: i64 = i64(0)
        self.text: bytes = b""
        # a set: table[c] of a byte that is a character of its own (of a str: ASCII), wide the
        # same with every other byte in it; high, words (the set's code) and fold for the rest
        self.table: bytes = b""
        self.wide: bytes = b""
        self.high: i64 = i64(0)
        self.fold: i64 = i64(0)
        self.negated: bool = False
        self.whole: bool = False   # a REPEAT_ONE: what follows it can only be at the end of the run (_mark_whole)
        self.words: list[int] = []
        self.alts: list[_Node] = []


def _lower_ascii(c: i64) -> i64:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def _upper_ascii(c: i64) -> i64:
    if c >= 97 and c <= 122:
        return c - 32
    return c


def _charset(words: list[int], ch: int) -> bool:
    """Whether the character is a member of the set (sre_lib.h's charset)."""
    ok = True
    i = 0
    while True:
        op = words[i]
        i += 1
        if op == FAILURE:
            return not ok
        elif op == LITERAL:
            # <LITERAL> <code>
            if ch == words[i]:
                return ok
            i += 1
        elif op == CATEGORY:
            # <CATEGORY> <code>
            if _in_category(i64(words[i]), i64(ch)):
                return ok
            i += 1
        elif op == CHARSET:
            # <CHARSET> <bitmap>
            if ch < 256 and words[i + (ch >> 5)] >> (ch & 31) & 1 != 0:
                return ok
            i += 8
        elif op == RANGE:
            # <RANGE> <lower> <upper>
            if words[i] <= ch and ch <= words[i + 1]:
                return ok
            i += 2
        elif op == RANGE_UNI_IGNORE:
            # <RANGE_UNI_IGNORE> <lower> <upper>
            # ch is already lower cased
            if words[i] <= ch and ch <= words[i + 1]:
                return ok
            uch = int(_upper_unicode(i64(ch)))
            if words[i] <= uch and uch <= words[i + 1]:
                return ok
            i += 2
        elif op == NEGATE:
            ok = not ok
        elif op == BIGCHARSET:
            # <BIGCHARSET> <blockcount> <256 blockindices> <blocks>
            count = words[i]
            i += 1
            if ch < 0x10000:
                block = words[i + (ch >> 10)] >> 8 * (ch >> 8 & 3) & 255
                if words[i + 64 + block * 8 + ((ch & 255) >> 5)] >> (ch & 31) & 1 != 0:
                    return ok
            i += 64 + count * 8
        else:
            # internal error -- there's not much we can do about it
            # here, so let's just pretend it didn't match...
            return False


def _in_set(node: _Node, c: i64) -> bool:
    """Whether the character is in the set, folded as the set says (without its table)."""
    if node.fold == _FOLD_NONE:
        r = _charset(node.words, int(c))
    elif node.fold == _FOLD_ASCII:
        r = _charset(node.words, int(_lower_ascii(c)))
    elif node.fold == _FOLD_UNICODE:
        r = _charset(node.words, int(_lower_unicode(c)))
    else:
        lo = _lower_ascii(c)
        up = _upper_ascii(c)
        r = _charset(node.words, int(lo)) or (up != lo and _charset(node.words, int(up)))
    return r != node.negated


def _high_of(words: list[int], fold: int, negated: bool) -> int:
    """What the characters that are not ASCII do in a set."""
    if fold == _FOLD_UNICODE:
        return _HIGH_ASK   # (some of them fold to ASCII)
    some = False
    every = False
    i = 0
    while words[i] != FAILURE:
        op = words[i]
        i += 1
        if op == NEGATE:
            negated = not negated
        elif op == LITERAL:
            some = some or words[i] >= 128
            i += 1
        elif op == CATEGORY:
            category = words[i]
            if category >= CATEGORY_UNI_DIGIT:
                some = True
            elif category % 2 == 1:
                every = True   # (what is not ASCII is in no other category)
            i += 1
        elif op == RANGE or op == RANGE_UNI_IGNORE:
            some = some or words[i + 1] >= 128
            i += 2
        elif op == CHARSET:
            for j in range(4, 8):
                some = some or words[i + j] != 0
            i += 8
        else:   # BIGCHARSET
            some = True
            i += 65 + words[i] * 8
    if every:
        return _HIGH_NONE if negated else _HIGH_ALL
    if some:
        return _HIGH_ASK
    return _HIGH_ALL if negated else _HIGH_NONE


def _utf8(c: int, out: bytearray) -> None:
    """The character as a str holds it (a surrogate in three bytes, as chr() makes one)."""
    if c < 0x80:
        out.append(c)
    elif c < 0x800:
        out.append(0xC0 | c >> 6)
        out.append(0x80 | c & 0x3F)
    elif c < 0x10000:
        out.append(0xE0 | c >> 12)
        out.append(0x80 | c >> 6 & 0x3F)
        out.append(0x80 | c & 0x3F)
    else:
        out.append(0xF0 | c >> 18)
        out.append(0x80 | c >> 12 & 0x3F)
        out.append(0x80 | c >> 6 & 0x3F)
        out.append(0x80 | c & 0x3F)


class _Linker:
    """Links a pattern's code into nodes."""

    def __init__(self, code: list[int], istext: bool) -> None:
        self.code = code
        self.istext = istext
        self.at = 0   # where block() stopped
        self.refers = False   # what a group holds is matched again, or asked for

    def set_node(self, words: list[int], fold: int, negated: bool) -> _Node:
        node = _Node(i64(_SET))
        node.words = words
        node.fold = i64(fold)
        node.negated = negated
        table = bytearray(256)
        limit = 128 if self.istext else 256
        for c in range(limit):
            if _in_set(node, i64(c)):
                table[c] = 1
        node.table = bytes(table)
        if self.istext:
            node.high = i64(_high_of(words, fold, negated))
            for c in range(128, 256):
                table[c] = 1
            node.wide = bytes(table)
        else:
            node.wide = node.table
        return node

    def one(self, i: int) -> _Node:
        """The node of the instruction at i, which matches one character; self.at: after it."""
        code = self.code
        op = code[i]
        if op == LITERAL and (code[i + 1] < 128 or not self.istext):
            self.at = i + 2
            c = code[i + 1]
            if c > 255:   # (of a bytes pattern: none)
                return self.set_node([FAILURE], _FOLD_NONE, False)
            node = _Node(i64(_BYTE))
            node.arg = i64(c)
            return node
        if op == ANY_ALL:
            self.at = i + 1
            return _Node(i64(_ALL))
        if op == ANY:
            self.at = i + 1
            return self.set_node([NEGATE, LITERAL, 10, FAILURE], _FOLD_NONE, False)
        if op == IN or op == IN_IGNORE or op == IN_UNI_IGNORE or op == IN_LOC_IGNORE:
            skip = code[i + 1]
            self.at = i + 1 + skip
            words = code[i + 2:i + 1 + skip]
            if op == IN:
                fold = _FOLD_NONE
            elif op == IN_IGNORE:
                fold = _FOLD_ASCII
            elif op == IN_UNI_IGNORE:
                fold = _FOLD_UNICODE
            else:
                fold = _FOLD_LOCALE
            return self.set_node(words, fold, False)
        if op == FAILURE:
            self.at = i + 1
            return self.set_node([FAILURE], _FOLD_NONE, False)
        self.at = i + 2
        words = [LITERAL, code[i + 1], FAILURE]
        if op == LITERAL:
            return self.set_node(words, _FOLD_NONE, False)
        if op == NOT_LITERAL:
            return self.set_node(words, _FOLD_NONE, True)
        if op == LITERAL_IGNORE or op == NOT_LITERAL_IGNORE:
            return self.set_node(words, _FOLD_ASCII, op == NOT_LITERAL_IGNORE)
        if op == LITERAL_UNI_IGNORE or op == NOT_LITERAL_UNI_IGNORE:
            return self.set_node(words, _FOLD_UNICODE, op == NOT_LITERAL_UNI_IGNORE)
        if op == LITERAL_LOC_IGNORE or op == NOT_LITERAL_LOC_IGNORE:
            return self.set_node(words, _FOLD_LOCALE, op == NOT_LITERAL_LOC_IGNORE)
        raise RuntimeError("invalid SRE code")

    def block(self, i: int, stop: int, ends: list[_Node]) -> list[_Node]:
        """Links the code from i to stop, or to a JUMP, after the nodes `ends`, whose next is not
        set yet; gives the nodes that end it. self.at: where it stopped."""
        code = self.code
        literal = bytearray()
        while i < stop:
            op = code[i]
            if op == LITERAL:
                c = code[i + 1]
                if self.istext:
                    _utf8(c, literal)
                    i += 2
                    continue
                if c < 256:
                    literal.append(c)
                    i += 2
                    continue
            if len(literal) > 0:
                ends = _after_ends(ends, _literal_node(literal))
                literal.clear()
            if op == JUMP:
                break
            if op == MARK:
                node = _Node(i64(_MARK))
                node.arg = i64(code[i + 1])
                i += 2
                ends = _after_ends(ends, node)
            elif op == SUCCESS:
                i += 1
                ends = _after_ends(ends, _Node(i64(_SUCCESS)))
            elif op == FAILURE:
                i += 1
                ends = _after_ends(ends, _Node(i64(_FAILURE)))
            elif op == AT:
                node = _Node(i64(_AT))
                node.arg = i64(code[i + 1])
                i += 2
                ends = _after_ends(ends, node)
            elif op == INFO:
                i += 1 + code[i + 1]
            elif op == REPEAT_ONE or op == MIN_REPEAT_ONE or op == POSSESSIVE_REPEAT_ONE:
                # <REPEAT_ONE> <skip> <1=min> <2=max> item <SUCCESS> tail
                if op == REPEAT_ONE:
                    node = _Node(i64(_REPEAT_ONE))
                elif op == MIN_REPEAT_ONE:
                    node = _Node(i64(_MIN_REPEAT_ONE))
                else:
                    node = _Node(i64(_POSSESSIVE_REPEAT_ONE))
                node.lo = i64(code[i + 2])
                node.hi = i64(code[i + 3] if code[i + 3] != MAXREPEAT else _NO_LIMIT)
                node.sub = self.one(i + 4)
                i += 1 + code[i + 1]
                ends = _after_ends(ends, node)
            elif op == BRANCH:
                # <BRANCH> <0=skip> code <JUMP> ... <NULL>
                node = _Node(i64(_BRANCH))
                ends = _after_ends(ends, node)
                ends = []
                i += 1
                while code[i] != 0:
                    head = _Node(i64(_ALT))
                    head.arg = i64(-1)
                    node.alts.append(head)
                    skip = code[i]
                    ends.extend(self.block(i + 1, i + skip, [head]))
                    i += skip
                i += 1
            elif op == REPEAT:
                # <REPEAT> <skip> <1=min> <2=max> item <UNTIL> tail
                until = i + 1 + code[i + 1]
                node = _Node(i64(_REPEAT))
                node.lo = i64(code[i + 2])
                node.hi = i64(code[i + 3])
                ends = _after_ends(ends, node)
                last = _Node(i64(_MAX_UNTIL if code[until] == MAX_UNTIL else _MIN_UNTIL))
                node.nxt = last
                node.sub = self.body(i + 4, until, last)
                ends = [last]
                i = until + 1
            elif op == POSSESSIVE_REPEAT:
                # <POSSESSIVE_REPEAT> <skip> <1=min> <2=max> pattern <SUCCESS> tail
                until = i + 1 + code[i + 1]
                node = _Node(i64(_POSSESSIVE_REPEAT))
                node.lo = i64(code[i + 2])
                node.hi = i64(code[i + 3])
                ends = _after_ends(ends, node)
                node.sub = self.body(i + 4, until, _Node(i64(_SUCCESS)))
                i = until + 1
            elif op == ATOMIC_GROUP:
                # <ATOMIC_GROUP> <skip> pattern <SUCCESS> tail
                node = _Node(i64(_ATOMIC_GROUP))
                ends = _after_ends(ends, node)
                skip = i + 1 + code[i + 1]
                node.sub = self.body(i + 2, skip - 1, _Node(i64(_SUCCESS)))
                i = skip
            elif op == ASSERT or op == ASSERT_NOT:
                # <ASSERT> <skip> <back> <pattern>
                node = _Node(i64(_ASSERT if op == ASSERT else _ASSERT_NOT))
                node.arg = i64(code[i + 2])
                ends = _after_ends(ends, node)
                skip = i + 1 + code[i + 1]
                node.sub = self.body(i + 3, skip - 1, _Node(i64(_SUCCESS)))
                if node.sub.op <= _ALL and node.sub.nxt.op == _SUCCESS:
                    node.lo = i64(1)
                i = skip
            elif (op == GROUPREF or op == GROUPREF_IGNORE or op == GROUPREF_UNI_IGNORE
                  or op == GROUPREF_LOC_IGNORE):
                self.refers = True
                node = _Node(i64(_GROUPREF))
                node.arg = i64(code[i + 1] * 2)
                if op == GROUPREF_UNI_IGNORE:
                    node.fold = i64(_FOLD_UNICODE)
                elif op != GROUPREF:
                    node.fold = i64(_FOLD_ASCII)
                i += 2
                ends = _after_ends(ends, node)
            elif op == GROUPREF_EXISTS:
                # <GROUPREF_EXISTS> <group> <skip> codeyes <JUMP> codeno ...
                self.refers = True
                node = _Node(i64(_GROUPREF_EXISTS))
                node.arg = i64(code[i + 1] * 2)
                ends = _after_ends(ends, node)
                yes = _Node(i64(_ALT))
                no = _Node(i64(_ALT))
                node.alts.append(yes)
                node.alts.append(no)
                target = i + 1 + code[i + 2]
                ends = self.block(i + 3, target, [yes])
                if self.at < target:   # it stopped at a JUMP: there is a no
                    i = target - 1 + code[target - 1]
                    ends.extend(self.block(target, i, [no]))
                else:
                    ends.append(no)
                    i = target
            else:
                node = self.one(i)
                i = self.at
                ends = _after_ends(ends, node)
        if len(literal) > 0:
            ends = _after_ends(ends, _literal_node(literal))
        self.at = i
        return ends

    def body(self, i: int, stop: int, last: _Node) -> _Node:
        """The first node of the code from i to stop, which goes on at `last`."""
        head = _Node(i64(_ALT))
        _after_ends(self.block(i, stop, [head]), last)
        return head.nxt


def _after_ends(ends: list[_Node], node: _Node) -> list[_Node]:
    for e in ends:
        e.nxt = node
    return [node]


def _literal_node(literal: bytearray) -> _Node:
    if len(literal) == 1:
        node = _Node(i64(_BYTE))
        node.arg = i64(literal[0])
        return node
    node = _Node(i64(_TEXT))
    node.text = bytes(literal)
    node.size = i64(len(literal))
    node.arg = i64(literal[0])
    return node


class _First:
    """The bytes a match from a node can start with: those marked, while `known`."""

    def __init__(self) -> None:
        self.table = bytearray(256)
        self.known = True
        self.budget = 200   # nodes to look at

    def add(self, node: _Node) -> None:
        while self.known:
            self.budget -= 1
            op = int(node.op)
            if self.budget < 0:
                self.known = False
            elif op == _BYTE or op == _TEXT:
                self.table[int(node.arg)] = 1
                return
            elif op == _SET:
                self.budget -= 12   # (256 bytes to look at)
                table = node.table if node.high == _HIGH_NONE else node.wide
                for c in range(256):
                    if table[c] != 0:
                        self.table[c] = 1
                return
            elif op == _MARK or op == _AT or op == _ASSERT or op == _ASSERT_NOT or op == _ALT:
                node = node.nxt
            elif op == _REPEAT_ONE or op == _MIN_REPEAT_ONE or op == _POSSESSIVE_REPEAT_ONE:
                self.add(node.sub)
                if node.lo > 0:
                    return
                node = node.nxt
            elif op == _REPEAT:
                self.add(node.sub)
                if node.lo > 0:
                    return
                node = node.nxt.nxt
            elif op == _POSSESSIVE_REPEAT:
                self.add(node.sub)
                if node.lo > 0:
                    return
                node = node.nxt
            elif op == _ATOMIC_GROUP:
                node = node.sub
            elif op == _BRANCH or op == _GROUPREF_EXISTS:
                for alt in node.alts:
                    self.add(alt.nxt)
                return
            else:   # an end, a group: anything, or nothing at all
                self.known = False


# The places that _Heads looks at: the bits of a byte
_HEADS: Final = 8


class _Heads:
    """The bytes that each of a match's first places can have: bit k of masks[c] says that the byte at k may be c."""

    def __init__(self) -> None:
        self.masks = bytearray(256)
        self.budget = 400   # nodes to look at

    def one(self, node: _Node, at: int) -> bool:
        """The character of the node at that place: whether it is one byte in every match."""
        bit = 1 << at
        if node.op == _BYTE:
            self.masks[int(node.arg)] |= bit
            return True
        self.budget -= 12   # (256 bytes to look at)
        table = node.table if node.high == _HIGH_NONE else node.wide
        for c in range(256):
            if table[c] != 0:
                self.masks[c] |= bit
        return node.high == _HIGH_NONE

    def add(self, node: _Node, at: int) -> int:
        """Marks what a match has from the at-th place on, where the node matches; gives how many places every such
        match has bytes for that were marked."""
        while at < _HEADS:
            self.budget -= 1
            op = int(node.op)
            if self.budget < 0:
                return at
            if op == _BYTE or op == _SET:
                if not self.one(node, at):
                    return at + 1
                at += 1
            elif op == _TEXT:
                for c in node.text:
                    if at < _HEADS:
                        self.masks[c] |= 1 << at
                        at += 1
            elif op == _REPEAT_ONE or op == _MIN_REPEAT_ONE or op == _POSSESSIVE_REPEAT_ONE:
                if node.sub.op != _BYTE and node.sub.op != _SET:
                    return at
                for _ in range(min(int(node.lo), _HEADS)):
                    if at == _HEADS:
                        return at
                    if not self.one(node.sub, at):
                        return at + 1
                    at += 1
                if node.hi != node.lo:
                    return at
            elif op == _REPEAT or op == _POSSESSIVE_REPEAT:
                return self.add(node.sub, at) if node.lo > 0 else at
            elif op == _ATOMIC_GROUP:
                return self.add(node.sub, at)
            elif op == _BRANCH:
                least = _HEADS
                for alt in node.alts:
                    least = min(least, self.add(alt.nxt, at))
                return least
            elif op != _MARK and op != _AT and op != _ASSERT and op != _ASSERT_NOT and op != _ALT:
                return at   # (an end, a group, any character)
            node = node.nxt
        return at


# A width that has no limit, or is not known (bytes before a text that every match has)
_WIDE: Final = 1 << 20


class _Needed:
    """The longest text that every match of a pattern has, and the most bytes a match has before it."""

    def __init__(self, istext: bool) -> None:
        self.istext = istext
        self.text: bytes = b""
        self.before = _WIDE
        self.budget = 400   # nodes to look at

    def width(self, node: _Node) -> int:
        """The most bytes that one character of the node has, or its text."""
        if node.op == _TEXT:
            return int(node.size)
        return 4 if self.istext and (node.op == _ALL or (node.op == _SET and node.high != _HIGH_NONE)) else 1

    def after(self, node: _Node) -> tuple[_Node | None, int]:
        """The node that every match goes on at after this one, None where there is none, and the most bytes it has
        in between."""
        self.budget -= 1
        op = int(node.op)
        if self.budget < 0:
            return None, 0
        if op <= _ALL:
            return node.nxt, self.width(node)
        if op == _MARK or op == _AT or op == _ASSERT or op == _ASSERT_NOT or op == _ALT:
            return node.nxt, 0
        if op == _REPEAT_ONE or op == _MIN_REPEAT_ONE or op == _POSSESSIVE_REPEAT_ONE:
            return node.nxt, min(int(node.hi) * self.width(node.sub), _WIDE)
        if op == _REPEAT:
            return node.nxt.nxt, _WIDE
        if op == _POSSESSIVE_REPEAT or op == _ATOMIC_GROUP or op == _GROUPREF:
            return node.nxt, _WIDE
        if op == _BRANCH:
            # the first node of an alternative's way that is on the way of each
            met: dict[int, int] = {}
            join: _Node | None = None
            most = 0
            for k, alt in enumerate(node.alts):
                at: _Node | None = alt.nxt
                width = 0
                while at is not None:
                    if k == 0:
                        met[id(at)] = width
                        if len(node.alts) == 1:
                            return at, 0
                    elif id(at) in met and (join is None or at is join):
                        break
                    at, more = self.after(at)
                    width = min(width + more, _WIDE)
                if k == 0:
                    continue
                if at is None:
                    return None, 0
                join = at
                most = max(most, width, met[id(at)])
            return join, most
        return None, 0

    def find(self, start: _Node) -> None:
        at: _Node | None = start
        width = 0
        while at is not None:
            if at.op == _TEXT and at.size > len(self.text):
                self.text = at.text
                self.before = width
            at, more = self.after(at)
            width = min(width + more, _WIDE)


# How a search goes
_SEARCH_ALL: Final = 0       # every place
_SEARCH_BYTE: Final = 1      # the places of a byte
_SEARCH_TEXT: Final = 2      # the places of a text
_SEARCH_FIRST: Final = 3     # the places of the first bytes a match can have
_SEARCH_SET: Final = 4       # the places of a character of a set


class Program:
    """A pattern ready to run."""

    def __init__(self, code: list[int], groups: int, istext: bool) -> None:
        self.groups = groups
        self.istext = istext
        linker = _Linker(code, istext)
        head = _Node(i64(_ALT))
        linker.block(0, len(code), [head])
        self.node: _Node = head.nxt
        self.search_kind: i64 = i64(_SEARCH_ALL)
        self.least: i64 = i64(0)   # characters, of a match
        self.part: bytes = b""
        self.size: i64 = i64(0)
        self.byte: i64 = i64(0)
        self.literal: bool = False   # the part is the whole pattern
        self.first: bytes = b""
        self.heads: bytes = b""      # _Heads' masks, of so many places: none, or two or more
        self.places: i64 = i64(0)
        self.needed: bytes = b""     # a text that every match has, where a search looks for it; the most bytes before it
        self.before: i64 = i64(0)
        self.set: _Node = head
        _mark_alternatives(self.node)
        self.run: _Node | None = _run_of(self.node, istext) if not linker.refers else None
        if code[0] == INFO:
            flags = code[2]
            self.least = i64(code[3])
            if flags & SRE_INFO_PREFIX != 0:
                # <length> <skip> <prefix data> <overlap data>
                part = bytearray()
                fits = True
                for c in code[7:7 + code[5]]:
                    if istext:
                        _utf8(c, part)
                    elif c < 256:
                        part.append(c)
                    else:
                        fits = False
                if fits:
                    self.part = bytes(part)
                    self.size = i64(len(part))
                    self.byte = i64(part[0])
                    self.literal = flags & SRE_INFO_LITERAL != 0
                    self.search_kind = i64(_SEARCH_BYTE if len(part) == 1 else _SEARCH_TEXT)
                return
            if flags & SRE_INFO_CHARSET != 0:
                # The set the code gives, not one found from the nodes: CPython makes it with the
                # whole pattern's flags, so search() misses what a group's own would add
                # ((?a:\W) finds no letter that is not ASCII, though match() takes one).
                self.set = linker.set_node(code[5:1 + code[1]], _FOLD_NONE, False)
                self.first = self.set.table if self.set.high == _HIGH_NONE else self.set.wide
                self.search_kind = i64(_SEARCH_SET)
                self._look_ahead()
                return
        node = self.node
        if node.op == _AT and (node.arg == AT_BEGINNING or node.arg == AT_BEGINNING_STRING):
            return   # (one place alone)
        first = _First()
        first.add(node)
        if first.known:
            self.first = bytes(first.table)
            self.search_kind = i64(_SEARCH_FIRST)
            self._look_ahead()

    def _look_ahead(self) -> None:
        """The first places of a match, where more than the first are known, or a text that every match has: most places
        of a text are then passed over without a try of the pattern."""
        needed = _Needed(self.istext)
        needed.find(self.node)
        self.needed = needed.text
        self.before = i64(needed.before)
        if self.run is not None:
            return
        heads = _Heads()
        places = heads.add(self.node, 0)
        if places < 2:
            return
        for c in range(256):   # (a match starts in `first` alone)
            if self.first[c] == 0:
                heads.masks[c] &= 0xFE
        self.heads = bytes(heads.masks)
        self.places = i64(places)


def _mark_alternatives(start: _Node) -> None:
    """Gives each alternative of the branches reached from a node its first bytes, and each
    REPEAT_ONE those of what follows it."""
    seen: list[_Node] = [start]
    done: set[int] = set()
    while seen:
        node = seen.pop()
        while id(node) not in done:
            done.add(id(node))
            op = int(node.op)
            if op == _BRANCH:
                for alt in node.alts:
                    _mark_alternative(alt)
                    seen.append(alt.nxt)
            elif op == _GROUPREF_EXISTS:
                for alt in node.alts:
                    seen.append(alt.nxt)
            elif op == _REPEAT_ONE:
                _mark_alternative(node)   # (what may follow it)
                _mark_whole(node)
            elif node.sub is not node and op != _MIN_REPEAT_ONE and op != _POSSESSIVE_REPEAT_ONE:
                seen.append(node.sub)
            node = node.nxt


def _mark_whole(node: _Node) -> None:
    """Whether nothing that a REPEAT_ONE repeats may start what follows it: of the run's places only its end will do."""
    one = node.sub
    if node.arg == -1 or (one.op != _SET and one.op != _BYTE):
        return
    for c in range(256):
        if (one.wide[c] != 0 if one.op == _SET else one.arg == c) and (node.arg == c or (node.arg == -2 and node.table[c] != 0)):
            return
    node.whole = True


def _follows(table: bytes, c: i64, istext: bool) -> bool:
    # whether the byte may start what the table is of; the middle of a character does not
    return _flag(table, c) and not (istext and c & 0xC0 == 0x80)


def _back_to(st: State, node: _Node, floor: i64, ptr: i64) -> i64:
    """The last place from ptr back to floor at which what follows the REPEAT_ONE may match, or -1
    where there is none (it needs a character)."""
    text = st.text
    istext = st.program.istext
    table = node.table
    if ptr >= st.end:
        ptr = st.end - 1
    while ptr >= floor:
        if _follows(table, _load(text, ptr), istext):
            return ptr
        ptr -= 1
    return i64(-1)


def _run_of(node: _Node, istext: bool) -> _Node | None:
    """The repeat a pattern starts with, where nothing it repeats may start what follows it: then
    a search that fails at a place of a run fails at every later one of it (`(\\w+)@`), as the only
    end that may do is the run's. (Not for a pattern that refers to what a group holds.)"""
    while node.op == _MARK:
        node = node.nxt
    if node.op != _REPEAT_ONE or node.hi != _NO_LIMIT or (node.sub.op != _SET and node.sub.op != _BYTE):
        return None
    one = node.sub
    for c in range(128 if istext else 256):
        if one.table[c] != 0 if one.op == _SET else one.arg == c:
            if node.arg == c or (node.arg == -2 and node.table[c] != 0) or node.arg == -1:
                return None
    return node


def _after_run(st: State, node: _Node, ptr: i64) -> i64:
    """Where a search goes on that failed at ptr, for a pattern with such a repeat first."""
    text = st.text
    stop = _count(st, node.sub, ptr, i64(_NO_LIMIT))
    at = ptr
    while at < stop and _load(text, at) < 128:
        at += 1
    if at < stop and st.program.istext:   # (what its characters above ASCII may start is not known)
        stop = ptr
    if stop > ptr:
        return stop
    return _after(text, ptr) if st.program.istext else ptr + 1


def _mark_alternative(alt: _Node) -> None:
    alt.arg = i64(-1)
    node = alt.nxt
    while node.op == _MARK:
        node = node.nxt
    if node.op == _BYTE or node.op == _TEXT:
        alt.arg = node.arg
        return
    first = _First()
    first.add(node)
    if first.known:
        alt.table = bytes(first.table)
        alt.arg = i64(-2)


# -- the matcher ------------------------------------------------------------------------------------

# What waits for the matching of the rest: where match() goes on when it ends.
_J_NONE: Final = 0
_J_BRANCH: Final = 1
_J_REPEAT_ONE: Final = 2
_J_MIN_REPEAT_ONE: Final = 3
_J_REPEAT: Final = 4
_J_MAX_UNTIL_1: Final = 5
_J_MAX_UNTIL_2: Final = 6
_J_MAX_UNTIL_3: Final = 7
_J_MIN_UNTIL_1: Final = 8
_J_MIN_UNTIL_2: Final = 9
_J_MIN_UNTIL_3: Final = 10
_J_POSS_REPEAT_1: Final = 11
_J_POSS_REPEAT_2: Final = 12
_J_ATOMIC_GROUP: Final = 13
_J_ASSERT: Final = 14
_J_ASSERT_NOT: Final = 15


class _Repeat:
    """A repeat that is running (SRE_REPEAT)."""

    def __init__(self, node: _Node, prev: "_Repeat | None") -> None:
        self.count: i64 = i64(-1)
        self.node: _Node = node
        self.prev: _Repeat | None = prev
        self.last_ptr: i64 = i64(-1)


class _Frame:
    """An instruction that waits, with what it needs to go on."""

    def __init__(self, node: _Node) -> None:
        self.jump: i64 = i64(_J_NONE)
        self.node: _Node = node
        self.ptr: i64 = i64(0)
        self.toplevel: bool = False
        self.count: i64 = i64(0)
        self.lastmark: i64 = i64(-1)
        self.lastindex: i64 = i64(-1)
        self.last_ptr: i64 = i64(-1)
        self.rep: _Repeat | None = None
        self.below: _Frame = self
        self.above: _Frame | None = None


class State:
    """A pattern's matching in a text: where it is, the marks, what waits (SRE_STATE)."""

    def __init__(self, program: Program, text: Any, begin: i64, start: i64, end: i64) -> None:
        self.program: Program = program
        self.text: Any = text
        self.begin: i64 = begin    # the text's start, the match's, the text's end
        self.start: i64 = start
        self.end: i64 = end
        self.ptr: i64 = start      # where the match ends
        self.marks: list[i64] = [i64(-1)] * (program.groups * 2)
        self.lastmark: i64 = i64(-1)
        self.lastindex: i64 = i64(-1)
        self.must_advance: bool = False
        self.match_all: bool = False
        self.repeat: _Repeat | None = None
        self.saved: list[i64] = []   # the marks saved
        self.steps: i64 = i64(0)     # (the instructions run, for the interrupt checks)
        self.top: _Frame = _Frame(program.node)

    def again(self, text: Any, begin: i64, start: i64, end: i64) -> None:
        """Ready for another text: as a new one, but for the memory it holds already."""
        self.text = text
        self.begin = begin
        self.start = start
        self.end = end
        self.ptr = start
        self.must_advance = False
        self.match_all = False
        self.reset()

    def reset(self) -> None:
        self.lastmark = i64(-1)
        self.lastindex = i64(-1)
        self.repeat = None
        self.saved.clear()

    def advance(self) -> None:
        """After a match: the next search starts at its end, and an empty match there is no match
        again where this one was empty."""
        self.must_advance = self.ptr == self.start
        self.start = self.ptr
        self.reset()

    def mark(self, k: int) -> i64:
        """Where group k // 2 starts, or for an odd k ends; -1: it took no part."""
        return self.marks[k]

    def match(self) -> bool:
        self.ptr = self.start
        return _match(self, self.program.node, True)

    def search(self) -> bool:
        return _search(self)


def _save_marks(st: State, lastmark: i64) -> None:
    for i in range(int(lastmark) + 1):
        st.saved.append(st.marks[i])


def _restore_marks(st: State, lastmark: i64) -> None:
    n = int(lastmark) + 1
    at = len(st.saved) - n
    for i in range(n):
        st.marks[i] = st.saved[at + i]


def _drop_marks(st: State, lastmark: i64) -> None:
    for _ in range(int(lastmark) + 1):
        st.saved.pop()


def _is_word(st: State, at: i64, category: i64) -> bool:
    c = _load(st.text, at)
    if c >= 128 and st.program.istext:
        c = _code_at(st.text, at)
    return _in_category(category, c)


def _at(st: State, ptr: i64, at: i64) -> bool:
    """Check if the place is at the given position (sre_lib.h's at)."""
    if at == AT_BEGINNING or at == AT_BEGINNING_STRING:
        return ptr == st.begin
    if at == AT_BEGINNING_LINE:
        return ptr == st.begin or _load(st.text, ptr - 1) == 10
    if at == AT_END:
        return ptr == st.end or (st.end - ptr == 1 and _load(st.text, ptr) == 10)
    if at == AT_END_LINE:
        return ptr == st.end or _load(st.text, ptr) == 10
    if at == AT_END_STRING:
        return ptr == st.end
    if at == AT_BOUNDARY or at == AT_NON_BOUNDARY:
        category = i64(CATEGORY_WORD)
    elif at == AT_LOC_BOUNDARY or at == AT_LOC_NON_BOUNDARY:
        category = i64(CATEGORY_LOC_WORD)
    else:
        category = i64(CATEGORY_UNI_WORD)
    before = False
    if ptr > st.begin:
        before = _is_word(st, _before(st.text, ptr) if st.program.istext else ptr - 1, category)
    here = ptr < st.end and _is_word(st, ptr, category)
    boundary = at == AT_BOUNDARY or at == AT_LOC_BOUNDARY or at == AT_UNI_BOUNDARY
    return (before != here) == boundary


def _one(st: State, node: _Node, ptr: i64) -> i64:
    """The place after the character at ptr if the node matches it, else -1; ptr is before the end."""
    c = _load(st.text, ptr)
    if node.op == _BYTE:
        return ptr + 1 if c == node.arg else i64(-1)
    if node.op == _SET:
        if _flag(node.table, c):
            return ptr + 1
        if c < 128 or node.high == _HIGH_NONE:
            return i64(-1)
        if node.high == _HIGH_ASK and not _in_set(node, _code_at(st.text, ptr)):
            return i64(-1)
        return _after(st.text, ptr)
    # any character
    return _after(st.text, ptr) if c >= 128 and st.program.istext else ptr + 1


def _is_at(st: State, node: _Node, ptr: i64) -> bool:
    """Whether the node, one character or a text, matches at ptr."""
    if node.op == _TEXT:
        return _has_at(st.text, ptr, st.end, node.text)
    return ptr < st.end and _one(st, node, ptr) >= 0


def _count(st: State, node: _Node, ptr: i64, most: i64) -> i64:
    """The place after at most so many characters in a row that the node matches."""
    text = st.text
    end = st.end
    if node.op == _BYTE:
        if most < end - ptr:
            end = ptr + most
        byte = node.arg
        while ptr < end and _load(text, ptr) == byte:
            ptr += 1
        return ptr
    if node.op == _SET:
        if most >= end - ptr:
            # as many as there are
            table = node.wide if node.high == _HIGH_ALL else node.table
            while True:
                ptr = _span(text, ptr, end, table)
                if node.high != _HIGH_ASK or ptr >= end or _load(text, ptr) < 128:
                    return ptr
                if not _in_set(node, _code_at(text, ptr)):
                    return ptr
                ptr = _after(text, ptr)
        while most > 0 and ptr < end:
            to = _span(text, ptr, end if most >= end - ptr else ptr + most, node.table)
            most -= to - ptr
            ptr = to
            if most == 0 or ptr >= end or node.high == _HIGH_NONE or _load(text, ptr) < 128:
                return ptr
            if node.high == _HIGH_ASK and not _in_set(node, _code_at(text, ptr)):
                return ptr
            ptr = _after(text, ptr)
            most -= 1
        return ptr
    # any character
    if most >= end - ptr:
        return end
    if not st.program.istext:
        return ptr + most
    while most > 0 and ptr < end:
        ptr = _after(text, ptr)
        most -= 1
    return ptr


def _forward(st: State, ptr: i64, stop: i64, n: i64) -> i64:
    """The place n characters after ptr, or -1 where stop comes before it."""
    if not st.program.istext:
        return ptr + n if n <= stop - ptr else i64(-1)
    while n > 0:
        if ptr >= stop:
            return i64(-1)
        ptr = _after(st.text, ptr)
        n -= 1
    return ptr


def _backward(st: State, ptr: i64, n: i64) -> i64:
    """The place n characters before ptr, or -1 where the text begins after it."""
    if n > ptr - st.begin:
        return i64(-1)
    if not st.program.istext:
        return ptr - n
    while n > 0:
        if ptr <= st.begin:
            return i64(-1)
        ptr = _before(st.text, ptr)
        n -= 1
    return ptr


def _same_group(st: State, node: _Node, ptr: i64) -> i64:
    """The place after a group's text at ptr, or -1 (GROUPREF)."""
    group = int(node.arg)
    if node.arg >= st.lastmark:
        return i64(-1)
    p = st.marks[group]
    e = st.marks[group + 1]
    if p < 0 or e < p:
        return i64(-1)
    if node.fold == _FOLD_NONE:
        n = e - p
        # (an empty text matches past the end too: search(s, 6, 3))
        if n > 0 and (n > st.end - ptr or not _same_bytes(st.text, ptr, p, n)):
            return i64(-1)
        return ptr + n
    text = st.text
    istext = st.program.istext
    while p < e:
        if ptr >= st.end:
            return i64(-1)
        a = _load(text, ptr)
        b = _load(text, p)
        if istext and a >= 128:
            a = _code_at(text, ptr)
        if istext and b >= 128:
            b = _code_at(text, p)
        if node.fold == _FOLD_UNICODE:
            if _lower_unicode(a) != _lower_unicode(b):
                return i64(-1)
        elif _lower_ascii(a) != _lower_ascii(b):
            return i64(-1)
        ptr = _after(text, ptr) if istext else ptr + 1
        p = _after(text, p) if istext else p + 1
    return ptr


def _stands(st: State, node: _Node, ptr: i64) -> bool:
    """Whether an assertion about one character or a text (its lo is 1) holds at ptr."""
    i = _backward(st, ptr, node.arg)
    return (i >= 0 and _is_at(st, node.sub, i)) == (node.op == _ASSERT)


def _wait(st: State, jump: i64, node: _Node, ptr: i64, toplevel: bool) -> _Frame:
    """A new context's place: what waits while the rest is matched (DO_JUMP)."""
    top = st.top
    free = top.above   # one that was left
    if free is not None:
        f = free
    else:
        f = _Frame(node)
        f.below = top
        top.above = f
    st.top = f
    f.jump = jump
    f.node = node
    f.ptr = ptr
    f.toplevel = toplevel
    return f


def _next_alternative(st: State, node: _Node, i: i64, ptr: i64) -> i64:
    """The first alternative from the i-th that the byte at ptr does not rule out, or -1."""
    alts = node.alts
    n = i64(len(alts))
    c = _load(st.text, ptr) if ptr < st.end else i64(-1)
    while i < n:
        alt = alts[int(i)]
        if alt.arg == -1 or (c >= 0 and (alt.arg == c or (alt.arg == -2 and _flag(alt.table, c)))):
            return i
        i += 1
    return i64(-1)


def _match(st: State, node: _Node, toplevel: bool) -> bool:
    """Check if the text matches the pattern from st.ptr on; where it does, st.ptr is its end."""
    text = st.text
    end = st.end
    ptr = st.ptr
    base = st.top
    steps = st.steps
    while True:
        steps += 1
        if steps & 4095 == 0:
            _poll()   # (a loop of a standard module has no check for an interrupt of its own)
        # one instruction: it goes on with `continue`, and fails or succeeds by leaving the tests
        ret = False
        op = node.op
        if op == _BYTE:
            if ptr < end and _load(text, ptr) == node.arg:
                ptr += 1
                node = node.nxt
                continue

        elif op == _SET:
            if ptr < end:
                c = _load(text, ptr)
                if _flag(node.table, c):
                    ptr += 1
                    node = node.nxt
                    continue
                if c >= 128 and node.high != _HIGH_NONE:
                    if node.high == _HIGH_ALL or _in_set(node, _code_at(text, ptr)):
                        ptr = _after(text, ptr)
                        node = node.nxt
                        continue

        elif op == _TEXT:
            if _has_at(text, ptr, end, node.text):
                ptr += node.size
                node = node.nxt
                continue

        elif op == _MARK:
            # <MARK> <gid>
            i = node.arg
            if i & 1 != 0:
                st.lastindex = (i >> 1) + 1
            if i > st.lastmark:
                # lastmark is the highest valid index in marks. If it is increased by more than 1,
                # the intervening marks must be set to -1 to signal
                # that these marks have not been encountered.
                j = st.lastmark + 1
                while j < i:
                    st.marks[int(j)] = i64(-1)
                    j += 1
                st.lastmark = i
            st.marks[int(i)] = ptr
            node = node.nxt
            continue

        elif op == _REPEAT_ONE:
            # match repeated sequence (maximizing regexp)
            if node.lo <= end - ptr:
                start = ptr
                ptr = _count(st, node.sub, start, node.hi)
                floor = start if node.lo == 0 else _forward(st, start, ptr, node.lo)
                if node.whole:
                    if floor >= 0 and ptr < end:
                        c = _load(text, ptr)
                        if c == node.arg or (node.arg == -2 and _flag(node.table, c)):
                            node = node.nxt
                            continue
                    floor = i64(-1)
                if floor >= 0:
                    # ptr points to the tail of the target string: check if the rest of the
                    # pattern matches, and backtrack if not
                    if (node.nxt.op == _SUCCESS and ptr == end and
                            not (toplevel and st.must_advance and ptr == st.start)):
                        # tail is empty.  we're finished
                        ret = True
                    else:
                        # skip positions where the rest of the pattern cannot possibly match: it
                        # starts with a literal, or with one of some bytes
                        if node.arg >= 0:
                            ptr = _rfind_byte(text, floor, ptr if ptr < end else end - 1, node.arg)
                        elif node.arg == -2:
                            ptr = _back_to(st, node, floor, ptr)
                        if ptr >= floor:
                            f = _wait(st, i64(_J_REPEAT_ONE), node, ptr, toplevel)
                            f.count = floor
                            f.lastmark = st.lastmark
                            f.lastindex = st.lastindex
                            if st.repeat is not None:
                                _save_marks(st, st.lastmark)
                            node = node.nxt
                            continue

        elif op == _SUCCESS:
            # end of pattern
            ret = not (toplevel and ((st.match_all and ptr != end) or
                                     (st.must_advance and ptr == st.start)))

        elif op == _BRANCH:
            # alternation
            i = _next_alternative(st, node, i64(0), ptr)
            if i >= 0:
                later = _next_alternative(st, node, i + 1, ptr)
                if later < 0:   # (the last that may do: where it fails, so does the branch)
                    node = node.alts[int(i)].nxt
                    continue
                f = _wait(st, i64(_J_BRANCH), node, ptr, toplevel)
                f.count = later
                f.lastmark = st.lastmark
                f.lastindex = st.lastindex
                if st.repeat is not None:
                    _save_marks(st, st.lastmark)
                node = node.alts[int(i)].nxt
                continue

        elif op == _AT:
            if _at(st, ptr, node.arg):
                node = node.nxt
                continue

        elif op == _ALL:
            if ptr < end:
                ptr = _after(text, ptr) if st.program.istext else ptr + 1
                node = node.nxt
                continue

        elif op == _MAX_UNTIL:
            # maximizing repeat
            rep = st.repeat
            if rep is None:
                raise RuntimeError("invalid SRE code")
            count = rep.count + 1
            if count < rep.node.lo:
                # not enough matches
                rep.count = count
                f = _wait(st, i64(_J_MAX_UNTIL_1), node, ptr, toplevel)
                f.rep = rep
                f.count = count
                node = rep.node.sub
                continue
            if (count < rep.node.hi or rep.node.hi == MAXREPEAT) and ptr != rep.last_ptr:
                # we may have enough matches, but if we can
                # match another item, do so
                rep.count = count
                f = _wait(st, i64(_J_MAX_UNTIL_2), node, ptr, toplevel)
                f.rep = rep
                f.count = count
                f.lastmark = st.lastmark
                f.lastindex = st.lastindex
                _save_marks(st, st.lastmark)
                # zero-width match protection
                f.last_ptr = rep.last_ptr
                rep.last_ptr = ptr
                node = rep.node.sub
                continue
            # cannot match more repeated items here.  make sure the
            # tail matches
            st.repeat = rep.prev
            f = _wait(st, i64(_J_MAX_UNTIL_3), node, ptr, toplevel)
            f.rep = rep
            node = node.nxt
            continue

        elif op == _REPEAT:
            # create repeat context.  all the hard work is done
            # by the UNTIL operator (MAX_UNTIL, MIN_UNTIL)
            rep = _Repeat(node, st.repeat)
            st.repeat = rep
            f = _wait(st, i64(_J_REPEAT), node, ptr, toplevel)
            f.rep = rep
            node = node.nxt
            continue

        elif op == _MIN_REPEAT_ONE:
            # match repeated sequence (minimizing regexp)
            if node.lo <= end - ptr:
                if node.lo > 0:
                    # count using pattern min as the maximum
                    start = ptr
                    ptr = _count(st, node.sub, start, node.lo)
                    ptr = _forward(st, start, ptr, node.lo)
                if ptr >= 0:
                    if (node.nxt.op == _SUCCESS and
                            not (toplevel and ((st.match_all and ptr != end) or
                                               (st.must_advance and ptr == st.start)))):
                        # tail is empty.  we're finished
                        ret = True
                    else:
                        f = _wait(st, i64(_J_MIN_REPEAT_ONE), node, ptr, toplevel)
                        f.count = node.lo
                        f.lastmark = st.lastmark
                        f.lastindex = st.lastindex
                        if st.repeat is not None:
                            _save_marks(st, st.lastmark)
                        node = node.nxt
                        continue

        elif op == _POSSESSIVE_REPEAT_ONE:
            # match repeated sequence (maximizing regexp) without
            # backtracking
            if node.lo <= end - ptr:
                start = ptr
                ptr = _count(st, node.sub, start, node.hi)
                if node.lo == 0 or _forward(st, start, ptr, node.lo) >= 0:
                    node = node.nxt
                    continue

        elif op == _GROUPREF:
            # match backreference
            ptr = _same_group(st, node, ptr)
            if ptr >= 0:
                node = node.nxt
                continue

        elif op == _GROUPREF_EXISTS:
            i = i64(1)
            if node.arg < st.lastmark:
                p = st.marks[int(node.arg)]
                e = st.marks[int(node.arg) + 1]
                if p >= 0 and e >= p:
                    i = i64(0)
            node = node.alts[int(i)].nxt
            continue

        elif node.lo == 1 and (op == _ASSERT or op == _ASSERT_NOT):
            if _stands(st, node, ptr):
                node = node.nxt
                continue

        elif op == _ASSERT:
            # assert subpattern
            i = _backward(st, ptr, node.arg)
            if i >= 0:
                f = _wait(st, i64(_J_ASSERT), node, ptr, toplevel)
                ptr = i
                toplevel = False
                node = node.sub
                continue

        elif op == _ASSERT_NOT:
            # assert not subpattern
            i = _backward(st, ptr, node.arg)
            if i < 0:
                node = node.nxt
                continue
            f = _wait(st, i64(_J_ASSERT_NOT), node, ptr, toplevel)
            f.lastmark = st.lastmark
            f.lastindex = st.lastindex
            if st.repeat is not None:
                _save_marks(st, st.lastmark)
            ptr = i
            toplevel = False
            node = node.sub
            continue

        elif op == _MIN_UNTIL:
            # minimizing repeat
            rep = st.repeat
            if rep is None:
                raise RuntimeError("invalid SRE code")
            count = rep.count + 1
            if count < rep.node.lo:
                # not enough matches
                rep.count = count
                f = _wait(st, i64(_J_MIN_UNTIL_1), node, ptr, toplevel)
                f.rep = rep
                f.count = count
                node = rep.node.sub
                continue
            # see if the tail matches
            st.repeat = rep.prev
            f = _wait(st, i64(_J_MIN_UNTIL_2), node, ptr, toplevel)
            f.rep = rep
            f.count = count
            f.lastmark = st.lastmark
            f.lastindex = st.lastindex
            if st.repeat is not None:
                _save_marks(st, st.lastmark)
            node = node.nxt
            continue

        elif op == _ATOMIC_GROUP:
            f = _wait(st, i64(_J_ATOMIC_GROUP), node, ptr, toplevel)
            toplevel = False
            node = node.sub
            continue

        elif op == _POSSESSIVE_REPEAT:
            # create possessive repeat contexts.
            rep = _Repeat(node, st.repeat)
            st.repeat = rep
            f = _wait(st, i64(_J_POSS_REPEAT_1), node, ptr, toplevel)
            f.rep = rep
            f.count = i64(0)
            toplevel = False
            if node.lo > 0:
                node = node.sub
                continue
            # (no matches are required: as after them)
            ret = True
            f.count = i64(-1)

        # the instruction ended with ret: back to what waits for it, until one goes on
        while True:
            f = st.top
            if f is base:
                st.steps = steps
                if ret:
                    st.ptr = ptr
                return ret
            st.top = f.below
            jump = f.jump
            toplevel = f.toplevel

            if jump == _J_BRANCH:
                if ret:
                    if st.repeat is not None:
                        _drop_marks(st, f.lastmark)
                    continue
                if st.repeat is not None:
                    _restore_marks(st, f.lastmark)
                st.lastmark = f.lastmark
                st.lastindex = f.lastindex
                ptr = f.ptr
                i = f.count
                later = _next_alternative(st, f.node, i + 1, ptr)
                if later >= 0:
                    f.count = later
                    st.top = f
                elif st.repeat is not None:
                    _drop_marks(st, f.lastmark)
                node = f.node.alts[int(i)].nxt
                break

            elif jump == _J_REPEAT_ONE:
                if ret:
                    if st.repeat is not None:
                        _drop_marks(st, f.lastmark)
                    continue
                if st.repeat is not None:
                    _restore_marks(st, f.lastmark)
                st.lastmark = f.lastmark
                st.lastindex = f.lastindex
                ptr = f.ptr
                floor = f.count
                node = f.node
                if ptr > floor:
                    ptr = _before(text, ptr) if st.program.istext else ptr - 1
                    if node.arg >= 0:
                        ptr = _rfind_byte(text, floor, ptr, node.arg)
                    elif node.arg == -2:
                        ptr = _back_to(st, node, floor, ptr)
                    if ptr >= floor:
                        f.ptr = ptr
                        st.top = f
                        node = node.nxt
                        break
                if st.repeat is not None:
                    _drop_marks(st, f.lastmark)

            elif jump == _J_MIN_REPEAT_ONE:
                if ret:
                    if st.repeat is not None:
                        _drop_marks(st, f.lastmark)
                    continue
                if st.repeat is not None:
                    _restore_marks(st, f.lastmark)
                st.lastmark = f.lastmark
                st.lastindex = f.lastindex
                ptr = f.ptr
                node = f.node
                if ptr < end and f.count < node.hi:
                    ptr = _one(st, node.sub, ptr)
                    if ptr >= 0:
                        f.count += 1
                        f.ptr = ptr
                        st.top = f
                        node = node.nxt
                        break
                if st.repeat is not None:
                    _drop_marks(st, f.lastmark)

            elif jump == _J_REPEAT:
                rep = f.rep
                if rep is not None:
                    st.repeat = rep.prev

            elif jump == _J_MAX_UNTIL_1 or jump == _J_MIN_UNTIL_1:
                rep = f.rep
                if not ret and rep is not None:
                    rep.count = f.count - 1

            elif jump == _J_MAX_UNTIL_2:
                rep = f.rep
                if rep is not None:
                    rep.last_ptr = f.last_ptr
                    if ret:
                        _drop_marks(st, f.lastmark)
                        continue
                    _restore_marks(st, f.lastmark)
                    _drop_marks(st, f.lastmark)
                    st.lastmark = f.lastmark
                    st.lastindex = f.lastindex
                    rep.count = f.count - 1
                    # cannot match more repeated items here.  make sure the
                    # tail matches
                    ptr = f.ptr
                    st.repeat = rep.prev
                    f.jump = i64(_J_MAX_UNTIL_3)
                    st.top = f
                    node = f.node.nxt
                    break

            elif jump == _J_MAX_UNTIL_3:
                st.repeat = f.rep   # restore repeat before return

            elif jump == _J_MIN_UNTIL_2:
                rep = f.rep
                if rep is not None:
                    repeat_of_tail = st.repeat is not None
                    st.repeat = rep   # restore repeat before return
                    if ret:
                        if repeat_of_tail:
                            _drop_marks(st, f.lastmark)
                        continue
                    if repeat_of_tail:
                        _restore_marks(st, f.lastmark)
                        _drop_marks(st, f.lastmark)
                    st.lastmark = f.lastmark
                    st.lastindex = f.lastindex
                    ptr = f.ptr
                    if ((f.count < rep.node.hi or rep.node.hi == MAXREPEAT) and
                            ptr != rep.last_ptr):
                        rep.count = f.count
                        # zero-width match protection
                        f.last_ptr = rep.last_ptr
                        rep.last_ptr = ptr
                        f.jump = i64(_J_MIN_UNTIL_3)
                        st.top = f
                        node = rep.node.sub
                        break

            elif jump == _J_MIN_UNTIL_3:
                rep = f.rep
                if rep is not None:
                    rep.last_ptr = f.last_ptr
                    if not ret:
                        rep.count = f.count - 1

            elif jump == _J_POSS_REPEAT_1 or jump == _J_POSS_REPEAT_2:
                rep = f.rep
                node = f.node
                if rep is not None:
                    if jump == _J_POSS_REPEAT_1:
                        if not ret:
                            st.repeat = rep.prev
                            continue
                        f.count += 1
                        if f.count < node.lo:
                            # not enough matches
                            st.top = f
                            toplevel = False
                            node = node.sub
                            break
                        # (the place of the last match: none yet, so that the loop is entered)
                        f.ptr = i64(-1)
                        f.jump = i64(_J_POSS_REPEAT_2)
                    elif ret:
                        _drop_marks(st, f.lastmark)
                        f.count += 1
                    else:
                        _restore_marks(st, f.lastmark)
                        _drop_marks(st, f.lastmark)
                        st.lastmark = f.lastmark
                        st.lastindex = f.lastindex
                        ptr = f.ptr
                    # keep trying to match the body until the end is reached; zero-width match
                    # protection: a match that ends where the last one did ends the loop
                    if ((ret or jump == _J_POSS_REPEAT_1) and
                            (f.count < node.hi or node.hi == MAXREPEAT) and ptr != f.ptr):
                        f.lastmark = st.lastmark
                        f.lastindex = st.lastindex
                        _save_marks(st, st.lastmark)
                        f.ptr = ptr
                        st.top = f
                        toplevel = False
                        node = node.sub
                        break
                    st.repeat = rep.prev
                    node = node.nxt
                    break

            elif jump == _J_ATOMIC_GROUP:
                if ret:
                    node = f.node.nxt
                    break

            elif jump == _J_ASSERT:
                if ret:
                    ptr = f.ptr
                    node = f.node.nxt
                    break

            elif jump == _J_ASSERT_NOT:
                if ret:
                    if st.repeat is not None:
                        _drop_marks(st, f.lastmark)
                    ret = False
                    continue
                if st.repeat is not None:
                    _restore_marks(st, f.lastmark)
                    _drop_marks(st, f.lastmark)
                st.lastmark = f.lastmark
                st.lastindex = f.lastindex
                ptr = f.ptr
                node = f.node.nxt
                break


def _search(st: State) -> bool:
    """Look for the first match from st.start on: where there is one, st.start is its start."""
    program = st.program
    text = st.text
    end = st.end
    ptr = st.start
    node = program.node
    if ptr > end or program.least > end - ptr:
        return False
    kind = program.search_kind

    if kind == _SEARCH_BYTE or kind == _SEARCH_TEXT:
        # pattern starts with a literal
        st.must_advance = False
        while True:
            if kind == _SEARCH_BYTE:
                ptr = _find_byte(text, ptr, end, program.byte)
                if ptr >= end:
                    return False
            else:
                ptr = _find_part(text, ptr, end, program.part)
                if ptr < 0:
                    return False
            st.start = ptr
            if program.literal:
                st.ptr = ptr + program.size
                return True   # we got all of it
            st.ptr = ptr
            if _match(st, node, False):
                return True
            ptr += 1
            st.reset()

    if kind == _SEARCH_FIRST or kind == _SEARCH_SET:
        # pattern starts with a character from a known set
        st.must_advance = False
        # an assertion that starts it is tested before the rest is tried
        places = program.places
        asserts = (node.op == _ASSERT or node.op == _ASSERT_NOT) and node.lo == 1
        needs = len(program.needed) > 0
        seen = i64(-1)   # the first place of that text from ptr on
        while True:
            if needs:
                if ptr > seen:
                    seen = _find_part(text, ptr, end, program.needed)
                    if seen < 0:
                        return False
                if program.before < _WIDE and seen - program.before > ptr:
                    ptr = seen - program.before
                    if program.istext:
                        while _load(text, ptr) & 0xC0 == 0x80:   # (to where a character starts: `seen` is such a place)
                            ptr += 1
            if places != 0:
                ptr = _find_heads(text, ptr, end, program.heads, places)
            else:
                ptr = _skip(text, ptr, end, program.first)
            if ptr >= end:
                return False
            if asserts and not _stands(st, node, ptr):
                ptr = _after(text, ptr) if program.istext else ptr + 1
                continue
            if (kind == _SEARCH_FIRST or program.set.high != _HIGH_ASK or _load(text, ptr) < 128
                    or _in_set(program.set, _code_at(text, ptr))):
                st.start = ptr
                st.ptr = ptr
                if _match(st, node, False):
                    return True
                st.reset()
                if program.run is not None:
                    ptr = _after_run(st, program.run, ptr)
                    continue
            ptr = _after(text, ptr) if program.istext else ptr + 1

    # general case
    st.ptr = ptr
    if _match(st, node, True):
        return True
    st.must_advance = False
    if node.op == _AT and (node.arg == AT_BEGINNING or node.arg == AT_BEGINNING_STRING):
        st.start = end
        st.ptr = end
        return False
    while ptr < end:
        ptr = _after(text, ptr) if program.istext else ptr + 1
        st.reset()
        st.start = ptr
        st.ptr = ptr
        if _match(st, node, False):
            return True
    return False
