# SPDX-License-Identifier: MIT AND PSF-2.0
"""Internal support module for re: convert a re-style regular expression to its tree.

Adapted from CPython 3.14's Lib/re/_parser.py.
Copyright (c) 1998-2001 by Secret Labs AB. All rights reserved.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Of the
SRE library CPython says: This version of the SRE library can be redistributed under CNRI's
Python 1.6 license. For any other use, please contact Secret Labs AB (info@pythonware.com).
Portions of this engine have been developed in cooperation with CNRI. Hewlett-Packard provided
funding for 1.6 integration and other work.
Changes: type annotations; the tree's (op, av) pairs are objects of one class, Item, with a field
for each part of av; a bytes pattern is given as its latin-1 text; no FutureWarning; no \\N{...};
a template's literals and groups are two lists.
"""

from typing import Final

from ._constants import *

SPECIAL_CHARS: Final = ".\\[{()*+?^$|"
REPEAT_CHARS: Final = "*+?{"

DIGITS: Final = "0123456789"

OCTDIGITS: Final = "01234567"
HEXDIGITS: Final = "0123456789abcdefABCDEF"
ASCIILETTERS: Final = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"

WHITESPACE: Final = " \t\n\r\v\f"

FLAG_LETTERS: Final = "iLmsxau"

TYPE_FLAGS: Final = 292   # SRE_FLAG_ASCII | SRE_FLAG_LOCALE | SRE_FLAG_UNICODE
GLOBAL_FLAGS: Final = 128   # SRE_FLAG_DEBUG

# Maximal value returned by SubPattern.getwidth(). Must be larger than MAXREPEAT and MAXCODE: a
# width is only compared with MAXCODE and, below it, with another width.
MAXWIDTH: Final = 1099511627776


def _is_repeat(op: int) -> bool:
    return op == MIN_REPEAT or op == MAX_REPEAT or op == POSSESSIVE_REPEAT


def _escape_char(c: str) -> int:
    """The character \\c stands for, -1 where it stands for none (CPython's ESCAPES)."""
    if c == "a":
        return 7
    if c == "b":
        return 8
    if c == "f":
        return 12
    if c == "n":
        return 10
    if c == "r":
        return 13
    if c == "t":
        return 9
    if c == "v":
        return 11
    if c == "\\":
        return 92
    return -1


def _category(c: str) -> "Item | None":
    """What \\c stands for, a position or a set (CPython's CATEGORIES)."""
    if c == "A":
        return Item(AT, AT_BEGINNING_STRING)   # start of string
    if c == "b":
        return Item(AT, AT_BOUNDARY)
    if c == "B":
        return Item(AT, AT_NON_BOUNDARY)
    if c == "z" or c == "Z":
        return Item(AT, AT_END_STRING)   # end of string (\Z: obsolete)
    if c == "d":
        ch = CATEGORY_DIGIT
    elif c == "D":
        ch = CATEGORY_NOT_DIGIT
    elif c == "s":
        ch = CATEGORY_SPACE
    elif c == "S":
        ch = CATEGORY_NOT_SPACE
    elif c == "w":
        ch = CATEGORY_WORD
    elif c == "W":
        ch = CATEGORY_NOT_WORD
    else:
        return None
    return Item(IN, items=[Item(CATEGORY, ch)])


def _flag(c: str) -> int:
    """The flag an inline flag's letter sets (CPython's FLAGS)."""
    if c == "i":
        return SRE_FLAG_IGNORECASE
    if c == "L":
        return SRE_FLAG_LOCALE
    if c == "m":
        return SRE_FLAG_MULTILINE
    if c == "s":
        return SRE_FLAG_DOTALL
    if c == "x":
        return SRE_FLAG_VERBOSE
    if c == "a":
        return SRE_FLAG_ASCII
    return SRE_FLAG_UNICODE


class Item:
    """One instruction of a pattern's tree: CPython's pair (op, av), av's parts as fields.

    LITERAL, NOT_LITERAL       arg: the character
    CATEGORY, AT               arg: the category, the position
    GROUPREF                   arg: the group
    RANGE, RANGE_UNI_IGNORE    lo, hi
    IN                         items: the set's members
    BRANCH                     branches
    the repeats                lo, hi, sub: at least, at most, what is repeated
    SUBPATTERN                 arg: the group (0: none), lo, hi: the flags added and removed, sub
    ATOMIC_GROUP               sub
    ASSERT, ASSERT_NOT         arg: 1 ahead, -1 behind; sub
    GROUPREF_EXISTS            arg: the group; sub, other: the pattern if it matched, if not
    CHARSET, BIGCHARSET        data: words of the code (the compiler's)
    """

    def __init__(self, op: int, arg: int = 0, lo: int = 0, hi: int = 0,
                 items: "list[Item] | None" = None, sub: "SubPattern | None" = None,
                 other: "SubPattern | None" = None, branches: "list[SubPattern] | None" = None,
                 data: list[int] | None = None) -> None:
        self.op = op
        self.arg = arg
        self.lo = lo
        self.hi = hi
        self.items = items
        self.sub = sub
        self.other = other
        self.branches = branches
        self.data = data

    def same(self, o: "Item") -> bool:
        """CPython's == of two pairs: subpatterns are the same only as objects."""
        if self.op != o.op or self.arg != o.arg or self.lo != o.lo or self.hi != o.hi:
            return False
        if self.sub is not o.sub or self.other is not o.other:
            return False
        if self.op == BRANCH:
            mine = self.get_branches()
            theirs = o.get_branches()
            if len(mine) != len(theirs):
                return False
            for i in range(len(mine)):
                if mine[i] is not theirs[i]:
                    return False
            return True
        if self.op == IN:
            return same_items(self.get_items(), o.get_items())
        return True

    def get_items(self) -> "list[Item]":
        items = self.items
        assert items is not None
        return items

    def get_branches(self) -> "list[SubPattern]":
        branches = self.branches
        assert branches is not None
        return branches

    def get_sub(self) -> "SubPattern":
        sub = self.sub
        assert sub is not None
        return sub

    def get_data(self) -> list[int]:
        data = self.data
        assert data is not None
        return data


def same_items(a: list[Item], b: list[Item]) -> bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if not a[i].same(b[i]):
            return False
    return True


class State:
    """Keeps track of state for parsing."""

    def __init__(self) -> None:
        self.flags = 0
        self.groupdict: dict[str, int] = {}
        # the widths of the groups, -1 while one is open; group 0
        self.groupwidths_lo: list[int] = [-1]
        self.groupwidths_hi: list[int] = [-1]
        self.lookbehindgroups = -1   # (-1: in no lookbehind)
        self.grouprefpos: dict[int, int] = {}

    def groups(self) -> int:
        return len(self.groupwidths_lo)

    def opengroup(self, name: str | None) -> int:
        gid = self.groups()
        self.groupwidths_lo.append(-1)
        self.groupwidths_hi.append(-1)
        if self.groups() > MAXGROUPS:
            raise PatternError("too many groups")
        if name is not None:
            ogid = self.groupdict.get(name, 0)
            if ogid != 0:
                raise PatternError(f"redefinition of group name {name!r} as group {gid}; "
                                   f"was group {ogid}")
            self.groupdict[name] = gid
        return gid

    def closegroup(self, gid: int, p: "SubPattern") -> None:
        lo, hi = p.getwidth()
        self.groupwidths_lo[gid] = lo
        self.groupwidths_hi[gid] = hi

    def checkgroup(self, gid: int) -> bool:
        return gid < self.groups() and self.groupwidths_lo[gid] >= 0

    def checklookbehindgroup(self, gid: int, source: "Tokenizer") -> None:
        if self.lookbehindgroups >= 0:
            if not self.checkgroup(gid):
                raise source.error("cannot refer to an open group")
            if gid >= self.lookbehindgroups:
                raise source.error("cannot refer to group defined in the same "
                                   "lookbehind subpattern")


def _times(width: int, count: int) -> int:
    """width * count, at most MAXWIDTH, with no product larger than 64 bits."""
    if count != 0 and width > MAXWIDTH // count:
        return MAXWIDTH
    return width * count


class SubPattern:
    """A subpattern, in intermediate form."""

    def __init__(self, state: State, data: list[Item]) -> None:
        self.state = state
        self.data = data
        self.lo = -1   # (the width: not known yet)
        self.hi = -1

    def dump(self, level: int = 0) -> None:
        names = opnames()
        for item in self.data:
            op = item.op
            print(level * "  " + names[op], end="")
            if op == IN:
                # member sublanguage
                print()
                for a in item.get_items():
                    print((level + 1) * "  " + names[a.op], _shown(a))
            elif op == BRANCH:
                print()
                first = True
                for p in item.get_branches():
                    if not first:
                        print(level * "  " + "OR")
                    first = False
                    p.dump(level + 1)
            elif op == GROUPREF_EXISTS:
                print("", item.arg)
                item.get_sub().dump(level + 1)
                item_no = item.other
                if item_no is not None and len(item_no.data) > 0:
                    print(level * "  " + "ELSE")
                    item_no.dump(level + 1)
            elif op == ATOMIC_GROUP:
                print()
                item.get_sub().dump(level + 1)
            elif _is_repeat(op) or op == SUBPATTERN or op == ASSERT or op == ASSERT_NOT:
                if _is_repeat(op):
                    print("", item.lo, "MAXREPEAT" if item.hi == MAXREPEAT else str(item.hi))
                elif op == SUBPATTERN:
                    print("", "None" if item.arg == 0 else str(item.arg), item.lo, item.hi)
                else:
                    print("", item.arg)
                item.get_sub().dump(level + 1)
            elif op == FAILURE:
                print()
            else:
                print("", _shown(item))

    def getwidth(self) -> tuple[int, int]:
        """Determine the width (min, max) for this subpattern."""
        if self.lo >= 0:
            return self.lo, self.hi
        lo = 0
        hi = 0
        for item in self.data:
            op = item.op
            if op == BRANCH:
                i = MAXWIDTH
                j = 0
                for p in item.get_branches():
                    l, h = p.getwidth()
                    i = min(i, l)
                    j = max(j, h)
                lo = lo + i
                hi = hi + j
            elif op == ATOMIC_GROUP or op == SUBPATTERN:
                l, h = item.get_sub().getwidth()
                lo = lo + l
                hi = hi + h
            elif _is_repeat(op):
                l, h = item.get_sub().getwidth()
                lo = lo + _times(l, item.lo)
                if item.hi == MAXREPEAT and h != 0:
                    hi = MAXWIDTH
                else:
                    hi = hi + _times(h, item.hi)
            elif (op == ANY or op == RANGE or op == IN or op == LITERAL or op == NOT_LITERAL
                  or op == CATEGORY):
                lo = lo + 1
                hi = hi + 1
            elif op == GROUPREF:
                lo = lo + self.state.groupwidths_lo[item.arg]
                hi = hi + self.state.groupwidths_hi[item.arg]
            elif op == GROUPREF_EXISTS:
                l, h = item.get_sub().getwidth()
                item_no = item.other
                if item_no is not None:
                    l2, h2 = item_no.getwidth()
                    l = min(l, l2)
                    h = max(h, h2)
                else:
                    l = 0
                lo = lo + l
                hi = hi + h
            elif op == SUCCESS:
                break
            lo = min(lo, MAXWIDTH)
            hi = min(hi, MAXWIDTH)
        self.lo = lo
        self.hi = hi
        return lo, hi


def _shown(item: Item) -> str:
    """str() of the av of a pair without a subpattern."""
    op = item.op
    if op == ANY or op == NEGATE:
        return "None"
    if op == RANGE:
        return f"({item.lo}, {item.hi})"
    if op == AT:
        return atnames()[item.arg]
    if op == CATEGORY:
        return chnames()[item.arg]
    return str(item.arg)


class Tokenizer:
    """The pattern's tokens: a character, or a backslash with the character after it."""

    def __init__(self, string: str, istext: bool) -> None:
        self.istext = istext
        self.string = string
        self.index = 0
        self.next: str | None = None
        self._advance()

    def _advance(self) -> None:
        index = self.index
        if index >= len(self.string):
            self.next = None
            return
        char = self.string[index]
        if char == "\\":
            index += 1
            if index >= len(self.string):
                pattern: str | bytes = self.string if self.istext else self.string.encode("latin-1")
                raise PatternError("bad escape (end of pattern)", pattern, len(self.string) - 1)
            char += self.string[index]
        self.index = index + 1
        self.next = char

    def match(self, char: str) -> bool:
        if self.next == char:
            self._advance()
            return True
        return False

    def next_in(self, charset: str) -> bool:
        """Whether there is a next token and it is one of these characters."""
        c = self.next
        return c is not None and len(c) == 1 and c in charset

    def get(self) -> str | None:
        this = self.next
        self._advance()
        return this

    def take(self) -> str:
        """The next token, which there is."""
        this = self.next
        assert this is not None
        self._advance()
        return this

    def getwhile(self, n: int, charset: str) -> str:
        result = ""
        for _ in range(n):
            if not self.next_in(charset):
                break
            result += self.take()
        return result

    def getuntil(self, terminator: str, name: str) -> str:
        result = ""
        while True:
            c = self.next
            self._advance()
            if c is None:
                if not result:
                    raise self.error("missing " + name)
                raise self.error(f"missing {terminator}, unterminated name", len(result))
            if c == terminator:
                if not result:
                    raise self.error("missing " + name, 1)
                break
            result += c
        return result

    def tell(self) -> int:
        c = self.next
        return self.index - (0 if c is None else len(c))

    def seek(self, index: int) -> None:
        self.index = index
        self._advance()

    def error(self, msg: str, offset: int = 0) -> PatternError:
        if not self.istext:
            return PatternError(_ascii(msg), self.string.encode("latin-1"), self.tell() - offset)
        return PatternError(msg, self.string, self.tell() - offset)

    def checkgroupname(self, name: str, offset: int) -> None:
        if not (self.istext or name.isascii()):
            raise self.error("bad character in group name " + _ascii(repr(name)), len(name) + offset)
        if not name.isidentifier():
            raise self.error(f"bad character in group name {name!r}", len(name) + offset)


def _ascii(text: str) -> str:
    return text.encode("ascii", "backslashreplace").decode("ascii")


def _hex_escape(source: Tokenizer, escape: str, digits: int) -> tuple[str, int]:
    # \x, \u and \U: exactly so many digits
    escape += source.getwhile(digits, HEXDIGITS)
    if len(escape) != digits + 2:
        raise source.error("incomplete escape " + escape, len(escape))
    return escape, int(escape[2:], 16)


def _octal_error(source: Tokenizer, escape: str) -> PatternError:
    return source.error(f"octal escape value {escape} outside of range 0-0o377", len(escape))


def _coded_escape(source: Tokenizer, escape: str, c: str) -> int:
    """The character of \\x, \\u, \\U or \\N, -1 for another escape."""
    if c == "x":
        # hexadecimal escape (exactly two digits)
        return _hex_escape(source, escape, 2)[1]
    if c == "u" and source.istext:
        # unicode escape (exactly four digits)
        return _hex_escape(source, escape, 4)[1]
    if c == "U" and source.istext:
        # unicode escape (exactly eight digits)
        escape, value = _hex_escape(source, escape, 8)
        if value > 0x10FFFF:
            raise source.error("bad escape " + escape, len(escape))
        return value
    if c == "N" and source.istext:
        # named unicode escape e.g. \N{EM DASH}
        if not source.match("{"):
            raise source.error("missing {")
        charname = source.getuntil("}", "character name")
        raise source.error("\\N{...} is not supported by Snakehead yet (it needs unicodedata)",
                           len(charname) + 4)
    return -1


def _class_escape(source: Tokenizer, escape: str) -> Item:
    # handle escape code inside character class
    c = escape[1]
    char = _escape_char(c)
    if char >= 0:
        return Item(LITERAL, char)
    code = _category(c)
    if code is not None and code.op == IN:
        return code
    char = _coded_escape(source, escape, c)
    if char >= 0:
        return Item(LITERAL, char)
    if c in OCTDIGITS:
        # octal escape (up to three digits)
        escape += source.getwhile(2, OCTDIGITS)
        value = int(escape[1:], 8)
        if value > 0o377:
            raise _octal_error(source, escape)
        return Item(LITERAL, value)
    if c in DIGITS or c in ASCIILETTERS:
        raise source.error("bad escape " + escape, len(escape))
    return Item(LITERAL, ord(c))


def _escape(source: Tokenizer, escape: str, state: State) -> Item:
    # handle escape code in expression
    c = escape[1]
    code = _category(c)
    if code is not None:
        return code
    char = _escape_char(c)
    if char >= 0:
        return Item(LITERAL, char)
    char = _coded_escape(source, escape, c)
    if char >= 0:
        return Item(LITERAL, char)
    if c == "0":
        # octal escape
        escape += source.getwhile(2, OCTDIGITS)
        return Item(LITERAL, int(escape[1:], 8))
    if c in DIGITS:
        # octal escape *or* decimal group reference (sigh)
        if source.next_in(DIGITS):
            escape += source.take()
            if escape[1] in OCTDIGITS and escape[2] in OCTDIGITS and source.next_in(OCTDIGITS):
                # got three octal digits; this is an octal escape
                escape += source.take()
                value = int(escape[1:], 8)
                if value > 0o377:
                    raise _octal_error(source, escape)
                return Item(LITERAL, value)
        # not an octal escape, so this is a group reference
        group = int(escape[1:])
        if group < state.groups():
            if not state.checkgroup(group):
                raise source.error("cannot refer to an open group", len(escape))
            state.checklookbehindgroup(group, source)
            return Item(GROUPREF, group)
        raise source.error(f"invalid group reference {group}", len(escape) - 1)
    if c in ASCIILETTERS:
        raise source.error("bad escape " + escape, len(escape))
    return Item(LITERAL, ord(c))


def _uniq(items: list[Item]) -> list[Item]:
    # (a set's members have no subpatterns: the four numbers are the pair)
    seen: set[tuple[int, int, int, int]] = set()
    result: list[Item] = []
    for item in items:
        key = (item.op, item.arg, item.lo, item.hi)
        if key not in seen:
            seen.add(key)
            result.append(item)
    return result


def _parse_sub(source: Tokenizer, state: State, verbose: bool, nested: int) -> SubPattern:
    # parse an alternation: a|b|c

    items: list[SubPattern] = []
    while True:
        items.append(_parse(source, state, verbose, nested + 1, nested == 0 and not items))
        if not source.match("|"):
            break
        if nested == 0:
            verbose = state.flags & SRE_FLAG_VERBOSE != 0

    if len(items) == 1:
        return items[0]

    subpattern = SubPattern(state, [])

    # check if all items share a common prefix
    while _common_prefix(items):
        # all subitems start with a common "prefix".
        # move it out of the branch
        subpattern.data.append(items[0].data[0])
        for p in items:
            del p.data[0]

    # check if the branch can be replaced by a character set
    charset: list[Item] = []
    for p in items:
        if len(p.data) != 1:
            break
        item = p.data[0]
        if item.op == LITERAL:
            charset.append(item)
        elif item.op == IN and item.get_items()[0].op != NEGATE:
            charset.extend(item.get_items())
        else:
            break
    else:
        # we can store this as a character set instead of a
        # branch (the compiler may optimize this even more)
        subpattern.data.append(Item(IN, items=_uniq(charset)))
        return subpattern

    subpattern.data.append(Item(BRANCH, branches=items))
    return subpattern


def _common_prefix(items: list[SubPattern]) -> bool:
    if not items[0].data:
        return False
    prefix = items[0].data[0]
    for p in items:
        if not p.data or not p.data[0].same(prefix):
            return False
    return True


def _parse_set(source: Tokenizer, here: int) -> Item:
    # character set, after its "["
    members: list[Item] = []
    negate = source.match("^")
    # check remaining characters
    while True:
        this = source.get()
        if this is None:
            raise source.error("unterminated character set", source.tell() - here)
        if this == "]" and members:
            break
        elif this[0] == "\\":
            code1 = _class_escape(source, this)
        else:
            code1 = Item(LITERAL, ord(this))
        if source.match("-"):
            # potential range
            that = source.get()
            if that is None:
                raise source.error("unterminated character set", source.tell() - here)
            if that == "]":
                if code1.op == IN:
                    code1 = code1.get_items()[0]
                members.append(code1)
                members.append(Item(LITERAL, 45))   # "-"
                break
            if that[0] == "\\":
                code2 = _class_escape(source, that)
            else:
                code2 = Item(LITERAL, ord(that))
            if code1.op != LITERAL or code2.op != LITERAL or code2.arg < code1.arg:
                raise source.error(f"bad character range {this}-{that}",
                                   len(this) + 1 + len(that))
            members.append(Item(RANGE, 0, code1.arg, code2.arg))
        else:
            if code1.op == IN:
                code1 = code1.get_items()[0]
            members.append(code1)

    members = _uniq(members)
    # XXX: <fl> should move set optimization to compiler!
    if len(members) == 1 and members[0].op == LITERAL:
        # optimization
        if negate:
            return Item(NOT_LITERAL, members[0].arg)
        return members[0]
    if negate:
        members.insert(0, Item(NEGATE))
    # charmap optimization can't be added here because
    # global flags still are not known
    return Item(IN, items=members)


def _parse_repeat(source: Tokenizer, state: State, subpattern: SubPattern, this: str) -> None:
    # repeat previous item
    here = source.tell()
    lo = 0
    hi = MAXREPEAT
    if this == "?":
        hi = 1
    elif this == "+":
        lo = 1
    elif this == "{":
        if source.next == "}":
            subpattern.data.append(Item(LITERAL, 123))   # "{"
            return
        lo_digits = ""
        hi_digits = ""
        while source.next_in(DIGITS):
            lo_digits += source.take()
        if source.match(","):
            while source.next_in(DIGITS):
                hi_digits += source.take()
        else:
            hi_digits = lo_digits
        if not source.match("}"):
            subpattern.data.append(Item(LITERAL, 123))
            source.seek(here)
            return

        if lo_digits:
            lo = _repetition(lo_digits)
        if hi_digits:
            hi = _repetition(hi_digits)
            if hi < lo:
                raise source.error("min repeat greater than max repeat", source.tell() - here)
    # figure out which item to repeat
    if not subpattern.data or subpattern.data[-1].op == AT:
        raise source.error("nothing to repeat", source.tell() - here + len(this))
    last = subpattern.data[-1]
    if _is_repeat(last.op):
        raise source.error("multiple repeat", source.tell() - here + len(this))
    if last.op == SUBPATTERN and last.arg == 0 and last.lo == 0 and last.hi == 0:
        item = last.get_sub()
    else:
        item = SubPattern(state, [last])
    if source.match("?"):
        # Non-Greedy Match
        op = MIN_REPEAT
    elif source.match("+"):
        # Possessive Match (Always Greedy)
        op = POSSESSIVE_REPEAT
    else:
        # Greedy Match
        op = MAX_REPEAT
    subpattern.data[-1] = Item(op, 0, lo, hi, sub=item)


def _repetition(digits: str) -> int:
    # (a number of more than 18 digits is not read: it may not fit an int of 64 bits)
    digits = digits.lstrip("0")
    if len(digits) > 18 or int("0" + digits) >= MAXREPEAT:
        raise OverflowError("the repetition number is too large")
    return int("0" + digits)


def _parse(source: Tokenizer, state: State, verbose: bool, nested: int,
           first: bool = False) -> SubPattern:
    # parse a simple pattern
    subpattern = SubPattern(state, [])

    while True:

        this = source.next
        if this is None:
            break   # end of pattern
        if this == "|" or this == ")":
            break   # end of subpattern
        source.get()

        if verbose:
            # skip whitespace and comments
            if this in WHITESPACE:
                continue
            if this == "#":
                while True:
                    skipped = source.get()
                    if skipped is None or skipped == "\n":
                        break
                continue

        if this[0] == "\\":
            subpattern.data.append(_escape(source, this, state))

        elif this not in SPECIAL_CHARS:
            subpattern.data.append(Item(LITERAL, ord(this)))

        elif this == "[":
            subpattern.data.append(_parse_set(source, source.tell() - 1))

        elif this in REPEAT_CHARS:
            _parse_repeat(source, state, subpattern, this)

        elif this == ".":
            subpattern.data.append(Item(ANY))

        elif this == "(":
            start = source.tell() - 1
            capture = True
            atomic = False
            name: str | None = None
            add_flags = 0
            del_flags = 0
            if source.match("?"):
                # options
                char = source.get()
                if char is None:
                    raise source.error("unexpected end of pattern")
                if char == "P":
                    # python extensions
                    if source.match("<"):
                        # named group: skip forward to end of name
                        groupname = source.getuntil(">", "group name")
                        source.checkgroupname(groupname, 1)
                        name = groupname
                    elif source.match("="):
                        # named backreference
                        refname = source.getuntil(")", "group name")
                        source.checkgroupname(refname, 1)
                        gid = state.groupdict.get(refname, 0)
                        if gid == 0:
                            raise source.error(f"unknown group name {refname!r}", len(refname) + 1)
                        if not state.checkgroup(gid):
                            raise source.error("cannot refer to an open group", len(refname) + 1)
                        state.checklookbehindgroup(gid, source)
                        subpattern.data.append(Item(GROUPREF, gid))
                        continue

                    else:
                        char = source.get()
                        if char is None:
                            raise source.error("unexpected end of pattern")
                        raise source.error("unknown extension ?P" + char, len(char) + 2)
                elif char == ":":
                    # non-capturing group
                    capture = False
                elif char == "#":
                    # comment
                    while True:
                        if source.next is None:
                            raise source.error("missing ), unterminated comment",
                                               source.tell() - start)
                        if source.get() == ")":
                            break
                    continue

                elif char == "=" or char == "!" or char == "<":
                    # lookahead assertions
                    direction = 1
                    lookbehindgroups = -1
                    if char == "<":
                        char = source.get()
                        if char is None:
                            raise source.error("unexpected end of pattern")
                        if char != "=" and char != "!":
                            raise source.error("unknown extension ?<" + char, len(char) + 2)
                        direction = -1   # lookbehind
                        lookbehindgroups = state.lookbehindgroups
                        if lookbehindgroups < 0:
                            state.lookbehindgroups = state.groups()
                    p = _parse_sub(source, state, verbose, nested + 1)
                    if direction < 0:
                        if lookbehindgroups < 0:
                            state.lookbehindgroups = -1
                    if not source.match(")"):
                        raise source.error("missing ), unterminated subpattern",
                                           source.tell() - start)
                    if char == "=":
                        subpattern.data.append(Item(ASSERT, direction, sub=p))
                    elif p.data:
                        subpattern.data.append(Item(ASSERT_NOT, direction, sub=p))
                    else:
                        subpattern.data.append(Item(FAILURE))
                    continue

                elif char == "(":
                    # conditional backreference group
                    subpattern.data.append(_parse_conditional(source, state, verbose, nested, start))
                    continue

                elif char == ">":
                    # non-capturing, atomic group
                    capture = False
                    atomic = True
                elif char in FLAG_LETTERS or char == "-":
                    # flags
                    flags = _parse_flags(source, state, char)
                    if flags is None:   # global flags
                        if not first or subpattern.data:
                            raise source.error("global flags not at the start "
                                               "of the expression",
                                               source.tell() - start)
                        verbose = state.flags & SRE_FLAG_VERBOSE != 0
                        continue

                    add_flags, del_flags = flags
                    capture = False
                else:
                    raise source.error("unknown extension ?" + char, len(char) + 1)

            # parse group contents
            group = 0
            if capture:
                try:
                    group = state.opengroup(name)
                except PatternError as err:
                    raise source.error(err.msg, (0 if name is None else len(name)) + 1) from None
            sub_verbose = ((verbose or add_flags & SRE_FLAG_VERBOSE != 0) and
                           del_flags & SRE_FLAG_VERBOSE == 0)
            p = _parse_sub(source, state, sub_verbose, nested + 1)
            if not source.match(")"):
                raise source.error("missing ), unterminated subpattern", source.tell() - start)
            if group != 0:
                state.closegroup(group, p)
            if atomic:
                subpattern.data.append(Item(ATOMIC_GROUP, sub=p))
            else:
                subpattern.data.append(Item(SUBPATTERN, group, add_flags, del_flags, sub=p))

        elif this == "^":
            subpattern.data.append(Item(AT, AT_BEGINNING))

        else:   # "$"
            subpattern.data.append(Item(AT, AT_END))

    # unpack non-capturing groups
    data: list[Item] = []
    for item in subpattern.data:
        if item.op == SUBPATTERN and item.arg == 0 and item.lo == 0 and item.hi == 0:
            data.extend(item.get_sub().data)
        else:
            data.append(item)
    subpattern.data = data

    return subpattern


def _parse_conditional(source: Tokenizer, state: State, verbose: bool, nested: int,
                       start: int) -> Item:
    # (?(group)yes|no), after its second "("
    condname = source.getuntil(")", "group name")
    if not (condname.isdecimal() and condname.isascii()):
        source.checkgroupname(condname, 1)
        condgroup = state.groupdict.get(condname, 0)
        if condgroup == 0:
            raise source.error(f"unknown group name {condname!r}", len(condname) + 1)
    else:
        condgroup = _group_number(source, condname)
        if condgroup == 0:
            raise source.error("bad group number", len(condname) + 1)
        if condgroup not in state.grouprefpos:
            state.grouprefpos[condgroup] = source.tell() - len(condname) - 1
    state.checklookbehindgroup(condgroup, source)
    item_yes = _parse(source, state, verbose, nested + 1)
    item_no: SubPattern | None = None
    if source.match("|"):
        item_no = _parse(source, state, verbose, nested + 1)
        if source.next == "|":
            raise source.error("conditional backref with more than two branches")
    if not source.match(")"):
        raise source.error("missing ), unterminated subpattern", source.tell() - start)
    return Item(GROUPREF_EXISTS, condgroup, sub=item_yes, other=item_no)


def _group_number(source: Tokenizer, digits: str) -> int:
    # a group's number written in decimal, below MAXGROUPS
    short = digits.lstrip("0")
    if len(short) > 18 or int("0" + short) >= MAXGROUPS:
        raise source.error("invalid group reference " + short, len(digits) + 1)
    return int("0" + short)


def _parse_flags(source: Tokenizer, state: State, char: str) -> tuple[int, int] | None:
    add_flags = 0
    del_flags = 0
    if char != "-":
        while True:
            flag = _flag(char)
            if source.istext:
                if char == "L":
                    raise source.error("bad inline flags: cannot use 'L' flag with a str pattern")
            else:
                if char == "u":
                    raise source.error("bad inline flags: cannot use 'u' flag with a bytes pattern")
            add_flags |= flag
            if flag & TYPE_FLAGS != 0 and add_flags & TYPE_FLAGS != flag:
                raise source.error("bad inline flags: flags 'a', 'u' and 'L' are incompatible")
            following = source.get()
            if following is None:
                raise source.error("missing -, : or )")
            char = following
            if char == ")" or char == "-" or char == ":":
                break
            if char not in FLAG_LETTERS:
                msg = "unknown flag" if char.isalpha() else "missing -, : or )"
                raise source.error(msg, len(char))
    if char == ")":
        state.flags |= add_flags
        return None
    if add_flags & GLOBAL_FLAGS != 0:
        raise source.error("bad inline flags: cannot turn on global flag", 1)
    if char == "-":
        following = source.get()
        if following is None:
            raise source.error("missing flag")
        char = following
        if char not in FLAG_LETTERS:
            msg = "unknown flag" if char.isalpha() else "missing flag"
            raise source.error(msg, len(char))
        while True:
            flag = _flag(char)
            if flag & TYPE_FLAGS != 0:
                raise source.error("bad inline flags: cannot turn off flags 'a', 'u' and 'L'")
            del_flags |= flag
            following = source.get()
            if following is None:
                raise source.error("missing :")
            char = following
            if char == ":":
                break
            if char not in FLAG_LETTERS:
                msg = "unknown flag" if char.isalpha() else "missing :"
                raise source.error(msg, len(char))
    if del_flags & GLOBAL_FLAGS != 0:
        raise source.error("bad inline flags: cannot turn off global flag", 1)
    if add_flags & del_flags != 0:
        raise source.error("bad inline flags: flag turned on and off", 1)
    return add_flags, del_flags


def fix_flags(istext: bool, flags: int) -> int:
    # Check and fix flags according to the type of pattern (str or bytes)
    if istext:
        if flags & SRE_FLAG_LOCALE != 0:
            raise ValueError("cannot use LOCALE flag with a str pattern")
        if flags & SRE_FLAG_ASCII == 0:
            flags |= SRE_FLAG_UNICODE
        elif flags & SRE_FLAG_UNICODE != 0:
            raise ValueError("ASCII and UNICODE flags are incompatible")
    else:
        if flags & SRE_FLAG_UNICODE != 0:
            raise ValueError("cannot use UNICODE flag with a bytes pattern")
        if flags & SRE_FLAG_LOCALE != 0 and flags & SRE_FLAG_ASCII != 0:
            raise ValueError("ASCII and LOCALE flags are incompatible")
    return flags


def parse(string: str, istext: bool, flags: int = 0) -> SubPattern:
    """Parse a pattern into a list of items: string is its text, a bytes pattern's in latin-1."""

    source = Tokenizer(string, istext)

    state = State()
    state.flags = flags

    p = _parse_sub(source, state, flags & SRE_FLAG_VERBOSE != 0, 0)
    state.flags = fix_flags(istext, state.flags)

    if source.next is not None:
        assert source.next == ")"
        raise source.error("unbalanced parenthesis")

    for g in state.grouprefpos:
        if g >= state.groups():
            pattern: str | bytes = string if istext else string.encode("latin-1")
            raise PatternError(f"invalid group reference {g}", pattern, state.grouprefpos[g])

    if flags & SRE_FLAG_DEBUG != 0:
        p.dump()

    return p


def parse_template(source: str, istext: bool, groups: int,
                   groupindex: dict[str, int]) -> tuple[list[str], list[int]]:
    """Parse a replacement string into its literals and the groups between them.

    There is one literal more than there are groups: literals[0], groups[0], literals[1]...
    """
    s = Tokenizer(source, istext)
    literals: list[str] = []
    indices: list[int] = []
    literal: list[str] = []
    while True:
        this = s.get()
        if this is None:
            break   # end of replacement string
        if this[0] != "\\":
            literal.append(this)
            continue
        c = this[1]
        index = -1
        pos = 0
        if c == "g":
            if not s.match("<"):
                raise s.error("missing <")
            name = s.getuntil(">", "group name")
            pos = len(name) + 1
            if not (name.isdecimal() and name.isascii()):
                s.checkgroupname(name, 1)
                index = groupindex.get(name, -1)
                if index < 0:
                    raise IndexError(f"unknown group name {name!r}")
            else:
                index = _group_number(s, name)
        elif c == "0":
            if s.next_in(OCTDIGITS):
                this += s.take()
                if s.next_in(OCTDIGITS):
                    this += s.take()
            literal.append(chr(int(this[1:], 8) & 0xff))
        elif c in DIGITS:
            isoctal = False
            if s.next_in(DIGITS):
                this += s.take()
                if c in OCTDIGITS and this[2] in OCTDIGITS and s.next_in(OCTDIGITS):
                    this += s.take()
                    isoctal = True
                    value = int(this[1:], 8)
                    if value > 0o377:
                        raise _octal_error(s, this)
                    literal.append(chr(value))
            if not isoctal:
                index = int(this[1:])
                pos = len(this) - 1
        else:
            char = _escape_char(c)
            if char >= 0:
                this = chr(char)
            elif c in ASCIILETTERS:
                raise s.error("bad escape " + this, len(this))
            literal.append(this)
        if index >= 0:
            if index > groups:
                raise s.error(f"invalid group reference {index}", pos)
            literals.append("".join(literal))
            literal.clear()
            indices.append(index)
    literals.append("".join(literal))
    return literals, indices
