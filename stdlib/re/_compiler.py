# SPDX-License-Identifier: MIT AND PSF-2.0
"""Internal support module for re: convert a pattern's tree to the engine's code.

Adapted from CPython 3.14's Lib/re/_compiler.py.
Copyright (c) 1997-2001 by Secret Labs AB. All rights reserved.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Of the
SRE library CPython says: This version of the SRE library can be redistributed under CNRI's
Python 1.6 license. For any other use, please contact Secret Labs AB (info@pythonware.com).
Portions of this engine have been developed in cooperation with CNRI. Hewlett-Packard provided
funding for 1.6 integration and other work.
Changes: type annotations; a mode (CASED, ASCII_CASE, UNICODE_CASE) instead of the functions
iscased, tolower and the table fixes; a range is put into the character map in one loop; the bit
maps computed with shifts; dis() as a class.
"""

# mypy: disable-error-code="empty-body"

from typing import Final

from snakehead.pragma import cpp

from ._casefix import EXTRA_CASES
from ._constants import *
from ._parser import Item, SubPattern, TYPE_FLAGS, parse

# How characters match: as they are, or without case, ASCII's or Unicode's.
CASED: Final = 0
ASCII_CASE: Final = 1
UNICODE_CASE: Final = 2


@cpp("snakehead::re::lower", raises=False, pure=True, allocates=None)
def unicode_tolower(c: int, /) -> int: ...


@cpp("snakehead::re::iscased", raises=False, pure=True, allocates=None)
def unicode_iscased(c: int, /) -> bool: ...


def _tolower(mode: int, c: int) -> int:
    if mode == UNICODE_CASE:
        return unicode_tolower(c)
    return c + 32 if 65 <= c <= 90 else c


def _iscased(mode: int, c: int) -> bool:
    if mode == UNICODE_CASE:
        return unicode_iscased(c)
    return 65 <= c <= 90 or 97 <= c <= 122


def _case_mode(flags: int) -> int:
    # (of a pattern that ignores case by the locale the engine folds it: CASED)
    if flags & SRE_FLAG_IGNORECASE == 0 or flags & SRE_FLAG_LOCALE != 0:
        return CASED
    return UNICODE_CASE if flags & SRE_FLAG_UNICODE != 0 else ASCII_CASE


def _is_charset_all(charset: list[Item]) -> bool:
    return len(charset) == 1 and charset[0].op == NEGATE


def _combine_flags(flags: int, add_flags: int, del_flags: int) -> int:
    if add_flags & TYPE_FLAGS != 0:
        flags &= ~TYPE_FLAGS
    return (flags | add_flags) & ~del_flags


def _compile_literal(code: list[int], op: int, av: int, flags: int, mode: int) -> None:
    if flags & SRE_FLAG_IGNORECASE == 0:
        code.append(op)
        code.append(av)
    elif flags & SRE_FLAG_LOCALE != 0:
        code.append(op_locale_ignore(op))
        code.append(av)
    elif not _iscased(mode, av):
        code.append(op)
        code.append(av)
    else:
        lo = _tolower(mode, av)
        if mode == ASCII_CASE:
            code.append(op_ignore(op))
            code.append(lo)
        elif lo not in EXTRA_CASES:
            code.append(op_unicode_ignore(op))
            code.append(lo)
        else:
            code.append(IN_UNI_IGNORE)
            skip = len(code)
            code.append(0)
            if op == NOT_LITERAL:
                code.append(NEGATE)
            code.append(LITERAL)
            code.append(lo)
            for k in EXTRA_CASES[lo]:
                code.append(LITERAL)
                code.append(k)
            code.append(FAILURE)
            code[skip] = len(code) - skip


def _compile_in(code: list[int], items: list[Item], flags: int, mode: int) -> None:
    charset, hascased = _optimize_charset(items, mode)
    if not charset:
        code.append(FAILURE)
    elif _is_charset_all(charset):
        code.append(ANY_ALL)
    else:
        if flags & SRE_FLAG_IGNORECASE != 0 and flags & SRE_FLAG_LOCALE != 0:
            code.append(IN_LOC_IGNORE)
        elif not hascased:
            code.append(IN)
        elif mode == ASCII_CASE:
            code.append(IN_IGNORE)
        else:
            code.append(IN_UNI_IGNORE)
        skip = len(code)
        code.append(0)
        _compile_charset(charset, flags, code)
        code[skip] = len(code) - skip


def _compile(code: list[int], pattern: SubPattern, flags: int) -> None:
    # internal: compile a (sub)pattern
    mode = _case_mode(flags)
    for item in pattern.data:
        op = item.op
        if op == LITERAL or op == NOT_LITERAL:
            _compile_literal(code, op, item.arg, flags, mode)
        elif op == IN:
            _compile_in(code, item.get_items(), flags, mode)
        elif op == ANY:
            code.append(ANY_ALL if flags & SRE_FLAG_DOTALL != 0 else ANY)
        elif op == MIN_REPEAT or op == MAX_REPEAT or op == POSSESSIVE_REPEAT:
            sub = item.get_sub()
            simple = _simple(sub)
            if op == POSSESSIVE_REPEAT:
                code.append(POSSESSIVE_REPEAT_ONE if simple else POSSESSIVE_REPEAT)
            elif not simple:
                code.append(REPEAT)
            else:
                code.append(MIN_REPEAT_ONE if op == MIN_REPEAT else REPEAT_ONE)
            skip = len(code)
            code.append(0)
            code.append(item.lo)
            code.append(item.hi)
            _compile(code, sub, flags)
            if simple:
                code.append(SUCCESS)
                code[skip] = len(code) - skip
            else:
                code[skip] = len(code) - skip
                if op == POSSESSIVE_REPEAT:
                    code.append(SUCCESS)
                else:
                    code.append(MIN_UNTIL if op == MIN_REPEAT else MAX_UNTIL)
        elif op == SUBPATTERN:
            group = item.arg
            if group != 0:
                code.append(MARK)
                code.append((group - 1) * 2)
            _compile(code, item.get_sub(), _combine_flags(flags, item.lo, item.hi))
            if group != 0:
                code.append(MARK)
                code.append((group - 1) * 2 + 1)
        elif op == ATOMIC_GROUP:
            # Atomic Groups are handled by starting with an Atomic
            # Group op code, then putting in the atomic group pattern
            # and finally a success op code to tell any repeat
            # operations within the Atomic Group to stop eating and
            # pop their stack if they reach it
            code.append(ATOMIC_GROUP)
            skip = len(code)
            code.append(0)
            _compile(code, item.get_sub(), flags)
            code.append(SUCCESS)
            code[skip] = len(code) - skip
        elif op == SUCCESS or op == FAILURE:
            code.append(op)
        elif op == ASSERT or op == ASSERT_NOT:
            code.append(op)
            skip = len(code)
            code.append(0)
            sub = item.get_sub()
            if item.arg >= 0:
                code.append(0)   # look ahead
            else:
                lo, hi = sub.getwidth()
                if lo > MAXCODE:
                    raise PatternError("looks too much behind")
                if lo != hi:
                    raise PatternError("look-behind requires fixed-width pattern")
                code.append(lo)   # look behind
            _compile(code, sub, flags)
            code.append(SUCCESS)
            code[skip] = len(code) - skip
        elif op == AT:
            code.append(op)
            at = item.arg
            if flags & SRE_FLAG_MULTILINE != 0:
                at = at_multiline(at)
            if flags & SRE_FLAG_LOCALE != 0:
                at = at_locale(at)
            elif flags & SRE_FLAG_UNICODE != 0:
                at = at_unicode(at)
            code.append(at)
        elif op == BRANCH:
            code.append(op)
            tails: list[int] = []
            for branch in item.get_branches():
                skip = len(code)
                code.append(0)
                _compile(code, branch, flags)
                code.append(JUMP)
                tails.append(len(code))
                code.append(0)
                code[skip] = len(code) - skip
            code.append(FAILURE)   # end of branch
            for tail in tails:
                code[tail] = len(code) - tail
        elif op == CATEGORY:
            code.append(op)
            code.append(_category_code(item.arg, flags))
        elif op == GROUPREF:
            if flags & SRE_FLAG_IGNORECASE == 0:
                code.append(op)
            elif flags & SRE_FLAG_LOCALE != 0:
                code.append(GROUPREF_LOC_IGNORE)
            elif mode == ASCII_CASE:
                code.append(GROUPREF_IGNORE)
            else:
                code.append(GROUPREF_UNI_IGNORE)
            code.append(item.arg - 1)
        elif op == GROUPREF_EXISTS:
            code.append(op)
            code.append(item.arg - 1)
            skipyes = len(code)
            code.append(0)
            _compile(code, item.get_sub(), flags)
            item_no = item.other
            if item_no is not None and len(item_no.data) > 0:
                code.append(JUMP)
                skipno = len(code)
                code.append(0)
                code[skipyes] = len(code) - skipyes + 1
                _compile(code, item_no, flags)
                code[skipno] = len(code) - skipno
            else:
                code[skipyes] = len(code) - skipyes + 1
        else:
            raise PatternError(f"internal: unsupported operand type {opnames()[op]}")


def _category_code(ch: int, flags: int) -> int:
    if flags & SRE_FLAG_LOCALE != 0:
        return ch_locale(ch)
    if flags & SRE_FLAG_UNICODE != 0:
        return ch_unicode(ch)
    return ch


def _compile_charset(charset: list[Item], flags: int, code: list[int]) -> None:
    # compile charset subprogram
    for item in charset:
        op = item.op
        code.append(op)
        if op == NEGATE:
            pass
        elif op == LITERAL:
            code.append(item.arg)
        elif op == RANGE or op == RANGE_UNI_IGNORE:
            code.append(item.lo)
            code.append(item.hi)
        elif op == CHARSET or op == BIGCHARSET:
            code.extend(item.get_data())
        elif op == CATEGORY:
            code.append(_category_code(item.arg, flags))
        else:
            raise PatternError(f"internal: unsupported set operator {opnames()[op]}")
    code.append(FAILURE)


def _put(charmap: bytearray, c: int, mode: int) -> None:
    # c, folded already, and the characters that match it when case is ignored; the first of them
    # past the map is an IndexError
    charmap[c] = 1
    if mode == UNICODE_CASE and c in EXTRA_CASES:
        for k in EXTRA_CASES[c]:
            charmap[k] = 1


def _put_range(charmap: bytearray, lo: int, hi: int, mode: int) -> bool:
    # the range as far as the map goes; whether that is all of it
    size = len(charmap)
    if mode == CASED:
        for i in range(lo, min(hi + 1, size)):
            charmap[i] = 1
        return hi < size
    for i in range(lo, hi + 1):
        c = _tolower(mode, i)
        if c >= size:
            return False
        charmap[c] = 1
        if mode == UNICODE_CASE and c in EXTRA_CASES:
            for k in EXTRA_CASES[c]:
                if k >= size:
                    return False
                charmap[k] = 1
    return True


def _range_iscased(mode: int, lo: int, hi: int) -> bool:
    for i in range(lo, hi + 1):
        if _iscased(mode, i):
            return True
    return False


def _in_map(charmap: bytearray, c: int, mode: int) -> bool:
    # whether c and the characters that match it are within the map
    size = len(charmap)
    if c >= size:
        return False
    if mode == UNICODE_CASE and c in EXTRA_CASES:
        for k in EXTRA_CASES[c]:
            if k >= size:
                return False
    return True


def _optimize_charset(charset: list[Item], mode: int) -> tuple[list[Item], bool]:
    # internal: optimize character set
    out: list[Item] = []
    tail: list[Item] = []
    charmap = bytearray(256)
    hascased = False
    for item in charset:
        op = item.op
        while True:
            if op == LITERAL:
                av = item.arg
                if mode != CASED:   # IGNORECASE and not LOCALE
                    av = _tolower(mode, av)
                fits = _in_map(charmap, av, mode)
                if fits:
                    _put(charmap, av, mode)
                    if mode != CASED and not hascased and _iscased(mode, av):
                        hascased = True
                elif av != item.arg:
                    item = Item(LITERAL, av)
            elif op == RANGE:
                fits = _put_range(charmap, item.lo, item.hi, mode)
                if fits and mode != CASED and not hascased:
                    hascased = _range_iscased(mode, item.lo, item.hi)
            elif op == NEGATE:
                fits = True
                out.append(item)
            else:
                fits = True
                if op == CATEGORY:
                    for t in tail:
                        if t.op == CATEGORY and t.arg == ch_negate(item.arg):
                            # Optimize [\s\S] etc.
                            return ([] if out else [Item(NEGATE)]), False
                tail.append(item)
            if fits:
                break
            if len(charmap) == 256:
                # character set contains non-UCS1 character codes
                charmap += bytes(0xff00)
                continue
            # Character set contains non-BMP character codes.
            # For range, all BMP characters in the range are already
            # proceeded.
            if mode != CASED:   # IGNORECASE and not LOCALE
                # For now, IN_UNI_IGNORE+LITERAL and
                # IN_UNI_IGNORE+RANGE_UNI_IGNORE work for all non-BMP
                # characters, because two characters (at least one of
                # which is not in the BMP) match case-insensitively
                # if and only if:
                # 1) c1.lower() == c2.lower()
                # 2) c1.lower() == c2 or c1.lower().upper() == c2
                # Also, both c.lower() and c.lower().upper() are single
                # characters for every non-BMP character.
                if op == RANGE:
                    if mode == UNICODE_CASE:
                        item = Item(RANGE_UNI_IGNORE, 0, item.lo, item.hi)
                    hascased = True
                elif not hascased and _iscased(mode, item.arg):
                    hascased = True
            tail.append(item)
            break

    # compress character map
    runs: list[tuple[int, int]] = []
    q = 0
    few = True
    while True:
        p = charmap.find(1, q)
        if p < 0:
            break
        if len(runs) >= 2:
            few = False
            break
        q = charmap.find(0, p)
        if q < 0:
            runs.append((p, len(charmap)))
            break
        runs.append((p, q))
    if few:
        # use literal/range
        for p, q in runs:
            if q - p == 1:
                out.append(Item(LITERAL, p))
            else:
                out.append(Item(RANGE, 0, p, q - 1))
        out.extend(tail)
        # if the case was changed or new representation is more compact
        if hascased or len(out) < len(charset):
            return out, hascased
        # else original character set is good enough
        return charset, hascased

    # use bitmap
    if len(charmap) == 256:
        out.append(Item(CHARSET, data=_mk_bitmap(charmap)))
        out.extend(tail)
        return out, hascased

    # To represent a big charset, first a bitmap of all characters in the
    # set is constructed. Then, this bitmap is sliced into chunks of 256
    # characters, duplicate chunks are eliminated, and each chunk is
    # given a number. In the compiled expression, the charset is
    # represented by a 32-bit word sequence, consisting of one word for
    # the number of different chunks, a sequence of 256 bytes (64 words)
    # of chunk numbers indexed by their original chunk position, and a
    # sequence of 256-bit chunks (8 words each).

    # Compression is normally good: in a typical charset, large ranges of
    # Unicode will be either completely excluded (e.g. if only cyrillic
    # letters are to be matched), or completely included (e.g. if large
    # subranges of Kanji match). These ranges will be represented by
    # chunks of all one-bits or all zero-bits.

    # Matching can be also done efficiently: the more significant byte of
    # the Unicode character is an index into the chunk number, and the
    # less significant byte is a bit index in the chunk (just like the
    # CHARSET matching).

    whole = bytes(charmap)
    comps: dict[bytes, int] = {}
    mapping: list[int] = []
    chunks = bytearray()
    for i in range(0, 65536, 256):
        chunk = whole[i:i + 256]
        block = comps.get(chunk, -1)
        if block < 0:
            block = len(comps)
            comps[chunk] = block
            chunks += chunk
        mapping.append(block)
    data = [len(comps)]
    # (the block indices, four to a word, the first in the low byte)
    for i in range(0, 256, 4):
        data.append(mapping[i] | mapping[i + 1] << 8 | mapping[i + 2] << 16 | mapping[i + 3] << 24)
    data.extend(_mk_bitmap(chunks))
    out.append(Item(BIGCHARSET, data=data))
    out.extend(tail)
    return out, hascased


def _mk_bitmap(bits: bytearray) -> list[int]:
    data: list[int] = []
    for i in range(0, len(bits), 32):
        word = 0
        for j in range(32):
            if bits[i + j] != 0:
                word |= 1 << j
        data.append(word)
    return data


def _simple(p: SubPattern) -> bool:
    # check if this subpattern is a "simple" operator
    if len(p.data) != 1:
        return False
    item = p.data[0]
    op = item.op
    if op == SUBPATTERN:
        return item.arg == 0 and _simple(item.get_sub())
    return op == LITERAL or op == NOT_LITERAL or op == ANY or op == IN


def _generate_overlap_table(prefix: list[int]) -> list[int]:
    """
    Generate an overlap table for the following prefix.
    An overlap table is a table of the same size as the prefix which
    informs about the potential self-overlap for each index in the prefix:
    - if overlap[i] == 0, prefix[i:] can't overlap prefix[0:...]
    - if overlap[i] == k with 0 < k <= i, prefix[i-k+1:i+1] overlaps with
      prefix[0:k]
    """
    table = [0] * len(prefix)
    for i in range(1, len(prefix)):
        idx = table[i - 1]
        while prefix[i] != prefix[idx]:
            if idx == 0:
                table[i] = 0
                break
            idx = table[idx - 1]
        else:
            table[i] = idx + 1
    return table


class _Prefix:
    """A pattern's literal prefix, how much of it precedes the first group (-1: there is no
    group), and whether it is the whole pattern."""

    def __init__(self) -> None:
        self.prefix: list[int] = []
        self.skip = -1
        self.got_all = False


def _get_literal_prefix(pattern: SubPattern, flags: int) -> _Prefix:
    # look for literal prefix
    r = _Prefix()
    mode = _ignore_mode(flags)
    for item in pattern.data:
        if item.op == LITERAL:
            if mode != CASED and _iscased(mode, item.arg):
                break
            r.prefix.append(item.arg)
        elif item.op == SUBPATTERN:
            flags1 = _combine_flags(flags, item.lo, item.hi)
            if flags1 & SRE_FLAG_IGNORECASE != 0 and flags1 & SRE_FLAG_LOCALE != 0:
                break
            r1 = _get_literal_prefix(item.get_sub(), flags1)
            if r.skip < 0:
                if item.arg != 0:
                    r.skip = len(r.prefix)
                elif r1.skip >= 0:
                    r.skip = len(r.prefix) + r1.skip
            r.prefix.extend(r1.prefix)
            if not r1.got_all:
                break
        else:
            break
    else:
        r.got_all = True
    return r


def _ignore_mode(flags: int) -> int:
    # CPython's _get_iscased: ASCII's case where the locale's is ignored too
    if flags & SRE_FLAG_IGNORECASE == 0:
        return CASED
    return UNICODE_CASE if flags & SRE_FLAG_UNICODE != 0 else ASCII_CASE


def _get_charset_prefix(pattern: SubPattern, flags: int) -> list[Item] | None:
    while True:
        if not pattern.data:
            return None
        first = pattern.data[0]
        if first.op != SUBPATTERN:
            break
        flags = _combine_flags(flags, first.lo, first.hi)
        pattern = first.get_sub()
        if flags & SRE_FLAG_IGNORECASE != 0 and flags & SRE_FLAG_LOCALE != 0:
            return None

    mode = _ignore_mode(flags)
    if first.op == LITERAL:
        if mode != CASED and _iscased(mode, first.arg):
            return None
        return [first]
    elif first.op == BRANCH:
        charset: list[Item] = []
        for p in first.get_branches():
            if not p.data:
                return None
            item = p.data[0]
            if item.op == LITERAL and not (mode != CASED and _iscased(mode, item.arg)):
                charset.append(item)
            else:
                return None
        return charset
    elif first.op == IN:
        members = first.get_items()
        if mode != CASED:
            for item in members:
                if item.op == LITERAL:
                    if _iscased(mode, item.arg):
                        return None
                elif item.op == RANGE:
                    if item.hi > 0xffff:
                        return None
                    if _range_iscased(mode, item.lo, item.hi):
                        return None
        return members
    return None


def _compile_info(code: list[int], pattern: SubPattern, flags: int) -> None:
    # internal: compile an info block.  in the current version,
    # this contains min/max pattern width, and an optional literal
    # prefix or a character map
    lo, hi = pattern.getwidth()
    if hi > MAXCODE:
        hi = MAXCODE
    if lo == 0:
        code.extend([INFO, 4, 0, lo, hi])
        return
    # look for a literal prefix
    found = _Prefix()
    charset: list[Item] = []   # not used
    if not (flags & SRE_FLAG_IGNORECASE != 0 and flags & SRE_FLAG_LOCALE != 0):
        # look for literal prefix
        found = _get_literal_prefix(pattern, flags)
        # if no prefix, look for charset prefix
        if not found.prefix:
            first = _get_charset_prefix(pattern, flags)
            if first is not None and len(first) > 0:
                charset, hascased = _optimize_charset(first, CASED)
                assert not hascased
                if _is_charset_all(charset):
                    charset = []
    prefix = found.prefix
    # add an info block
    code.append(INFO)
    skip = len(code)
    code.append(0)
    # literal flag
    mask = 0
    if prefix:
        mask = SRE_INFO_PREFIX
        if found.skip < 0 and found.got_all:
            mask = mask | SRE_INFO_LITERAL
    elif charset:
        mask = mask | SRE_INFO_CHARSET
    code.append(mask)
    # pattern length
    code.append(min(lo, MAXCODE))
    code.append(hi)
    # add literal prefix
    if prefix:
        code.append(len(prefix))   # length
        code.append(found.skip if found.skip >= 0 else len(prefix))   # skip
        code.extend(prefix)
        # generate overlap table
        code.extend(_generate_overlap_table(prefix))
    elif charset:
        _compile_charset(charset, flags, code)
    code[skip] = len(code) - skip


def make_code(p: SubPattern, flags: int) -> list[int]:
    """The code of a pattern (CPython's _code)."""
    flags = p.state.flags | flags
    code: list[int] = []

    # compile info block
    _compile_info(code, p, flags)

    # compile the pattern
    _compile(code, p, flags)

    code.append(SUCCESS)

    return code


def _hex_code(code: list[int]) -> str:
    return "[" + ", ".join([f"{x:#010x}" for x in code]) + "]"


class _Dis:
    """What dis() prints with: the code, the labels met so far, the depth."""

    def __init__(self, code: list[int]) -> None:
        self.code = code
        self.labels: set[int] = set()
        self.level = 0
        self.offset_width = len(str(len(code) - 1))

    def line(self, start: int, text: str, to: int = -1) -> None:
        if to >= 0:
            self.labels.add(to)
            text += f" (to {to})"
        mark = ":" if start in self.labels else "."
        print(str(start).rjust(self.offset_width) + mark + " " + "  " * (self.level - 1) + text)

    def more(self, text: str) -> None:
        print(" " * (self.offset_width + 2 * self.level) + text)

    def dis(self, start: int, end: int) -> None:
        code = self.code
        names = opnames()
        self.level += 1
        i = start
        while i < end:
            start = i
            op = code[i]
            i += 1
            name = names[op]
            if (op == SUCCESS or op == FAILURE or op == ANY or op == ANY_ALL or op == MAX_UNTIL
                    or op == MIN_UNTIL or op == NEGATE):
                self.line(start, name)
            elif (op == LITERAL or op == NOT_LITERAL or op == LITERAL_IGNORE
                  or op == NOT_LITERAL_IGNORE or op == LITERAL_UNI_IGNORE
                  or op == NOT_LITERAL_UNI_IGNORE or op == LITERAL_LOC_IGNORE
                  or op == NOT_LITERAL_LOC_IGNORE):
                self.line(start, f"{name} {code[i]:#02x} ({chr(code[i])!r})")
                i += 1
            elif op == AT:
                self.line(start, f"{name} {atnames()[code[i]][3:]}")
                i += 1
            elif op == CATEGORY:
                self.line(start, f"{name} {chnames()[code[i]][9:]}")
                i += 1
            elif op == IN or op == IN_IGNORE or op == IN_UNI_IGNORE or op == IN_LOC_IGNORE:
                skip = code[i]
                self.line(start, f"{name} {skip}", i + skip)
                self.dis(i + 1, i + skip)
                i += skip
            elif op == RANGE or op == RANGE_UNI_IGNORE:
                lo = code[i]
                hi = code[i + 1]
                i += 2
                self.line(start, f"{name} {lo:#02x} {hi:#02x} ({chr(lo)!r}-{chr(hi)!r})")
            elif op == CHARSET:
                self.line(start, f"{name} {_hex_code(code[i:i + 8])}")
                i += 8
            elif op == BIGCHARSET:
                arg = code[i]
                i += 1
                mapping: list[int] = []
                for word in code[i:i + 64]:
                    for j in range(4):
                        mapping.append(word >> 8 * j & 255)
                self.line(start, f"{name} {arg} {mapping}")
                i += 64
                self.level += 1
                for j in range(arg):
                    self.more(_hex_code(code[i:i + 8]))
                    i += 8
                self.level -= 1
            elif (op == MARK or op == GROUPREF or op == GROUPREF_IGNORE
                  or op == GROUPREF_UNI_IGNORE or op == GROUPREF_LOC_IGNORE):
                self.line(start, f"{name} {code[i]}")
                i += 1
            elif op == JUMP:
                skip = code[i]
                self.line(start, f"{name} {skip}", i + skip)
                i += 1
            elif op == BRANCH:
                skip = code[i]
                self.line(start, f"{name} {skip}", i + skip)
                while skip != 0:
                    self.dis(i + 1, i + skip)
                    i += skip
                    start = i
                    skip = code[i]
                    if skip != 0:
                        self.line(start, f"branch {skip}", i + skip)
                    else:
                        self.line(start, "FAILURE")
                i += 1
            elif (op == REPEAT or op == REPEAT_ONE or op == MIN_REPEAT_ONE
                  or op == POSSESSIVE_REPEAT or op == POSSESSIVE_REPEAT_ONE):
                skip = code[i]
                self.line(start, f"{name} {skip} {code[i + 1]} {_count(code[i + 2])}", i + skip)
                self.dis(i + 3, i + skip)
                i += skip
            elif op == GROUPREF_EXISTS:
                skip = code[i + 1]
                self.line(start, f"{name} {code[i]} {skip}", i + skip)
                i += 2
            elif op == ASSERT or op == ASSERT_NOT:
                skip = code[i]
                self.line(start, f"{name} {skip} {code[i + 1]}", i + skip)
                self.dis(i + 2, i + skip)
                i += skip
            elif op == ATOMIC_GROUP:
                skip = code[i]
                self.line(start, f"{name} {skip}", i + skip)
                self.dis(i + 1, i + skip)
                i += skip
            elif op == INFO:
                skip = code[i]
                flags = code[i + 1]
                self.line(start, f"{name} {skip} {flags:#b} {code[i + 2]} {_count(code[i + 3])}", i + skip)
                at = i + 4
                if flags & SRE_INFO_PREFIX != 0:
                    prefix_len = code[i + 4]
                    self.more(f"  prefix_skip {code[i + 5]}")
                    at = i + 6
                    prefix = code[at:at + prefix_len]
                    text = "".join([chr(x) for x in prefix])
                    self.more("  prefix [" + ", ".join([f"{x:#02x}" for x in prefix]) + f"] ({text!r})")
                    at += prefix_len
                    self.more(f"  overlap {code[at:at + prefix_len]}")
                    at += prefix_len
                if flags & SRE_INFO_CHARSET != 0:
                    self.level += 1
                    self.more("in")
                    self.dis(at, i + skip)
                    self.level -= 1
                i += skip
            else:
                raise ValueError(name)

        self.level -= 1


def _count(n: int) -> str:
    return "MAXREPEAT" if n == MAXREPEAT else str(n)


def dis(code: list[int]) -> None:
    _Dis(code).dis(0, len(code))
