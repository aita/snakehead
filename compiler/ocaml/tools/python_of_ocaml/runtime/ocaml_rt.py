# SPDX-License-Identifier: MIT
"""What the translated program uses of OCaml's library. A string is bytes, a character an int; functions come last
among the arguments."""

from __future__ import annotations

import hashlib
import math
import os
import struct
import sys
import time
from collections.abc import Callable
from dataclasses import dataclass
from enum import Enum
from typing import Any


@dataclass(slots=True, frozen=True)
class Some[T]:
    v: T


@dataclass(slots=True)
class Cons[T]:
    """A list: [] is None. (Only the functions below write a tail, of a list they are making, as OCaml's own do.)"""

    head: T
    tail: Cons[T] | None


@dataclass(slots=True)
class Ref[T]:
    v: T


class NotFound(Exception):
    pass


class Failure(Exception):
    def __init__(self, a0: bytes) -> None:
        super().__init__()
        self.a0 = a0


class InvalidArgument(Exception):
    def __init__(self, a0: bytes) -> None:
        super().__init__()
        self.a0 = a0


class SysError(Exception):
    def __init__(self, a0: bytes) -> None:
        super().__init__()
        self.a0 = a0


def _sys_error(path: bytes, e: OSError) -> SysError:
    """what OCaml says of a system call that failed: the path, and the system's words"""
    why = e.strerror
    return SysError(path + b": " + why.encode("utf-8", "surrogateescape") if why is not None else path)


class Exit(Exception):
    pass


class MatchFailure(Exception):
    pass


class Unreachable(Exception):
    """assert false"""


# -- numbers -------------------------------------------------------------------


def int_div(a: int, b: int) -> int:
    return a // b if a >= 0 and b > 0 else _int_div_signed(a, b)


def _int_div_signed(a: int, b: int) -> int:
    q = abs(a) // abs(b)
    return int_wrap(q) if (a < 0) == (b < 0) else -q


def int_mod(a: int, b: int) -> int:
    return a % b if a >= 0 and b > 0 else _int_mod_signed(a, b)


def _int_mod_signed(a: int, b: int) -> int:
    r = abs(a) % abs(b)
    return -r if a < 0 else r


def int_lsr(a: int, n: int) -> int:
    return (a & 0x7FFFFFFFFFFFFFFF) >> n if a < 0 else a >> n


def compare_int(a: int, b: int) -> int:
    return -1 if a < b else 1 if a > b else 0


def compare_float(a: float, b: float) -> int:
    """OCaml's compare: nan is the least, and equal to itself"""
    if a != a or b != b:
        return (1 if a == a else 0) - (1 if b == b else 0)
    return -1 if a < b else 1 if a > b else 0


def compare_bool(a: bool, b: bool) -> int:
    return (1 if a else 0) - (1 if b else 0)


def compare_bytes(a: bytes, b: bytes) -> int:
    return -1 if a < b else 1 if a > b else 0


# (Nothing here passes 64 bits that matter: compiled with ints that wrap at 64 bits (--int 64), which is faster, the same
# numbers come out as with Python's.)
def _of_string(s: bytes, bits: int) -> Some[int] | None:
    """A decimal number of that many bits; or 0x, 0o, 0b, 0u and the bits, as OCaml reads them"""
    neg = s[:1] == b"-"
    t = s[1:] if neg or s[:1] == b"+" else s
    prefix = t[:2].lower()
    digit_bits = 4 if prefix == b"0x" else 3 if prefix == b"0o" else 1 if prefix == b"0b" else 0
    unsigned = digit_bits != 0 or prefix == b"0u"
    base = 1 << digit_bits if digit_bits != 0 else 10
    if unsigned:
        t = t[2:]
    if len(t) == 0 or t[0] == 95:
        return None
    most = (1 << (bits - 1)) - 1
    tenth = most // 5 if unsigned else most // 10
    last = 2 * (most - 5 * tenth) + 1 if unsigned else most - 10 * tenth + (1 if neg else 0)
    n = 0
    for c in t:
        if c == 95:
            continue
        d = c - 48 if 48 <= c <= 57 else (c | 32) - 87 if 97 <= (c | 32) <= 122 else 99
        if d >= base:
            return None
        if digit_bits != 0:
            if n >> (bits - digit_bits) & (base - 1) != 0:
                return None
            n = n << digit_bits | d
        else:
            # (a number already past the signed ones, which wrap, has one digit too many as well)
            if n < 0 or n > tenth or (n == tenth and d > last):
                return None
            n = n * 10 + d
    if neg:
        n = -n
    return Some(int_wrap(n) if bits == 63 else int64_wrap(n))


def int_of_string_opt(s: bytes) -> Some[int] | None:
    return _of_string(s, 63)


def int64_of_string_opt(s: bytes) -> Some[int] | None:
    return _of_string(s, 64)


def int_of_string(s: bytes) -> int:
    r = _of_string(s, 63)
    if r is None:
        raise Failure(b"int_of_string")
    return r.v


SMALL_NUMBERS = [str(i).encode() for i in range(1000)]


def string_of_int(n: int) -> bytes:
    if 0 <= n < 1000:
        return SMALL_NUMBERS[n]
    return str(n).encode()


def string_of_bool(b: bool) -> bytes:
    return b"true" if b else b"false"


# -- characters and strings ----------------------------------------------------


def string_of_char(c: int) -> bytes:
    return bytes([c])


def string_sub(s: bytes, start: int, n: int) -> bytes:
    if start < 0 or n < 0 or start + n > len(s):
        raise InvalidArgument(b"String.sub / Bytes.sub")
    return s[start : start + n]


def _rfind(s: bytes, c: int) -> int:
    i = len(s) - 1
    while i >= 0 and s[i] != c:
        i -= 1
    return i


def string_index_from_opt(s: bytes, i: int, c: int) -> Some[int] | None:
    if i < 0 or i > len(s):
        raise InvalidArgument(b"String.index_from_opt / Bytes.index_from_opt")
    k = s.find(c, i)
    return None if k < 0 else Some(k)


def string_index_opt(s: bytes, c: int) -> Some[int] | None:
    k = s.find(c)
    return None if k < 0 else Some(k)


def string_rindex_opt(s: bytes, c: int) -> Some[int] | None:
    k = _rfind(s, c)
    return None if k < 0 else Some(k)


def string_index(s: bytes, c: int) -> int:
    k = s.find(c)
    if k < 0:
        raise NotFound()
    return k


def string_for_all(s: bytes, f: Callable[[int], bool]) -> bool:
    for c in s:
        if not f(c):
            return False
    return True


def string_exists(s: bytes, f: Callable[[int], bool]) -> bool:
    for c in s:
        if f(c):
            return True
    return False


def string_iter(s: bytes, f: Callable[[int], None]) -> None:
    for c in s:
        f(c)


def string_make(n: int, c: int) -> bytes:
    return bytes([c]) * n


def string_concat(sep: bytes, l: Cons[bytes] | None) -> bytes:
    b = bytearray()
    first = True
    while l is not None:
        if not first:
            b.extend(sep)
        first = False
        b.extend(l.head)
        l = l.tail
    return bytes(b)


@dataclass(slots=True, frozen=True)
class UtfDecode:
    length: int
    uchar: int
    valid: bool


def _cont(s: bytes, i: int, low: int, high: int) -> bool:
    return i < len(s) and low <= s[i] <= high


def string_get_utf_8_uchar(s: bytes, i: int) -> UtfDecode:
    """The character at [i]; of bytes that are none, the longest part of one"""
    a = s[i]
    if a < 0x80:
        return UtfDecode(1, a, True)
    if 0xC2 <= a <= 0xDF:
        if _cont(s, i + 1, 0x80, 0xBF):
            return UtfDecode(2, (a & 31) << 6 | s[i + 1] & 63, True)
        return UtfDecode(1, 0xFFFD, False)
    if 0xE0 <= a <= 0xEF:
        if not _cont(s, i + 1, 0xA0 if a == 0xE0 else 0x80, 0x9F if a == 0xED else 0xBF):
            return UtfDecode(1, 0xFFFD, False)
        if not _cont(s, i + 2, 0x80, 0xBF):
            return UtfDecode(2, 0xFFFD, False)
        return UtfDecode(3, (a & 15) << 12 | (s[i + 1] & 63) << 6 | s[i + 2] & 63, True)
    if 0xF0 <= a <= 0xF4:
        if not _cont(s, i + 1, 0x90 if a == 0xF0 else 0x80, 0x8F if a == 0xF4 else 0xBF):
            return UtfDecode(1, 0xFFFD, False)
        if not _cont(s, i + 2, 0x80, 0xBF):
            return UtfDecode(2, 0xFFFD, False)
        if not _cont(s, i + 3, 0x80, 0xBF):
            return UtfDecode(3, 0xFFFD, False)
        return UtfDecode(4, (a & 7) << 18 | (s[i + 1] & 63) << 12 | (s[i + 2] & 63) << 6 | s[i + 3] & 63, True)
    return UtfDecode(1, 0xFFFD, False)


def uchar_utf_decode_length(d: UtfDecode) -> int:
    return d.length


def string_starts_with(prefix: bytes, s: bytes) -> bool:
    return s[: len(prefix)] == prefix


def string_ends_with(suffix: bytes, s: bytes) -> bool:
    return len(s) >= len(suffix) and s[len(s) - len(suffix) :] == suffix


def string_split_on_char(c: int, s: bytes) -> Cons[bytes] | None:
    r: Cons[bytes] | None = None
    for part in reversed(s.split(bytes([c]))):
        r = Cons(part, r)
    return r


def string_iteri(s: bytes, f: Callable[[int, int], None]) -> None:
    i = 0
    for c in s:
        f(i, c)
        i += 1


def string_init(n: int, f: Callable[[int], int]) -> bytes:
    b = bytearray(n)
    for i in range(n):
        b[i] = f(i)
    return bytes(b)


def string_map(s: bytes, f: Callable[[int], int]) -> bytes:
    b = bytearray(s)
    for i in range(len(s)):
        c = s[i]
        d = f(c)
        if d != c:
            b[i] = d
    return bytes(b)


def string_lowercase_ascii(s: bytes) -> bytes:
    return s.lower()


def string_uppercase_ascii(s: bytes) -> bytes:
    return s.upper()


def string_trim(s: bytes) -> bytes:
    i = 0
    j = len(s)
    while i < j and s[i] in b" \t\n\r\x0c":
        i += 1
    while j > i and s[j - 1] in b" \t\n\r\x0c":
        j -= 1
    return s[i:j]


def string_escaped(s: bytes) -> bytes:
    b = bytearray()
    for c in s:
        if c == 34 or c == 92:
            b.append(92)
            b.append(c)
        elif c == 10:
            b.extend(b"\\n")
        elif c == 9:
            b.extend(b"\\t")
        elif c == 13:
            b.extend(b"\\r")
        elif c == 8:
            b.extend(b"\\b")
        elif 32 <= c <= 126:
            b.append(c)
        else:
            b.append(92)
            b.append(48 + c // 100)
            b.append(48 + c // 10 % 10)
            b.append(48 + c % 10)
    return bytes(b)


def string_quoted(s: bytes) -> bytes:
    return b'"' + string_escaped(s) + b'"'


def char_chr(n: int) -> int:
    if n < 0 or n > 255:
        raise InvalidArgument(b"Char.chr")
    return n


# -- options -------------------------------------------------------------------


def option_map[A, B](o: Some[A] | None, f: Callable[[A], B]) -> Some[B] | None:
    return Some(f(o.v)) if o is not None else None


def option_bind[A, B](o: Some[A] | None, f: Callable[[A], Some[B] | None]) -> Some[B] | None:
    return f(o.v) if o is not None else None


def option_iter[A](o: Some[A] | None, f: Callable[[A], None]) -> None:
    if o is not None:
        f(o.v)


def option_value[A](o: Some[A] | None, default: A) -> A:
    return o.v if o is not None else default


def option_get[A](o: Some[A] | None) -> A:
    if o is None:
        raise InvalidArgument(b"option is None")
    return o.v


def option_fold[A, B](none: B, o: Some[A] | None, some: Callable[[A], B]) -> B:
    return some(o.v) if o is not None else none


def option_some[A](x: A) -> Some[A] | None:
    return Some(x)


def option_to_list[A](o: Some[A] | None) -> Cons[A] | None:
    return Cons(o.v, None) if o is not None else None


def option_is_some[A](o: Some[A] | None) -> bool:
    return o is not None


def option_is_none[A](o: Some[A] | None) -> bool:
    return o is None


# -- lists ---------------------------------------------------------------------


def of_array[A](a: list[A]) -> Cons[A] | None:
    r: Cons[A] | None = None
    for x in reversed(a):
        r = Cons(x, r)
    return r


def list_rev[T](l: Cons[T] | None) -> Cons[T] | None:
    r: Cons[T] | None = None
    while l is not None:
        r = Cons(l.head, r)
        l = l.tail
    return r


def list_rev_append[T](l: Cons[T] | None, r: Cons[T] | None) -> Cons[T] | None:
    while l is not None:
        r = Cons(l.head, r)
        l = l.tail
    return r


def append[T](a: Cons[T] | None, b: Cons[T] | None) -> Cons[T] | None:
    """a @ b"""
    if a is None or b is None:
        return b if a is None else a
    first = Cons(a.head, b)
    last = first
    a = a.tail
    while a is not None:
        c = Cons(a.head, b)
        last.tail = c
        last = c
        a = a.tail
    return first


def list_length[A](l: Cons[A] | None) -> int:
    n = 0
    while l is not None:
        n += 1
        l = l.tail
    return n


def list_hd[A](l: Cons[A] | None) -> A:
    if l is not None:
        return l.head
    raise Failure(b"hd")


def list_tl[A](l: Cons[A] | None) -> Cons[A] | None:
    if l is not None:
        return l.tail
    raise Failure(b"tl")


def list_nth[A](l: Cons[A] | None, n: int) -> A:
    if n < 0:
        raise InvalidArgument(b"List.nth")
    while l is not None:
        if n == 0:
            return l.head
        n -= 1
        l = l.tail
    raise Failure(b"nth")


def list_nth_opt[A](l: Cons[A] | None, n: int) -> Some[A] | None:
    if n < 0:
        raise InvalidArgument(b"List.nth")
    while l is not None:
        if n == 0:
            return Some(l.head)
        n -= 1
        l = l.tail
    return None


def list_init[A](n: int, f: Callable[[int], A]) -> Cons[A] | None:
    if n <= 0:
        return None
    first = Cons(f(0), None)
    last = first
    for i in range(1, n):
        c = Cons(f(i), None)
        last.tail = c
        last = c
    return first


def list_map[A, B](l: Cons[A] | None, f: Callable[[A], B]) -> Cons[B] | None:
    if l is None:
        return None
    first = Cons(f(l.head), None)
    last = first
    l = l.tail
    while l is not None:
        c = Cons(f(l.head), None)
        last.tail = c
        last = c
        l = l.tail
    return first


def list_rev_map[A, B](l: Cons[A] | None, f: Callable[[A], B]) -> Cons[B] | None:
    r: Cons[B] | None = None
    while l is not None:
        r = Cons(f(l.head), r)
        l = l.tail
    return r


def list_mapi[A, B](l: Cons[A] | None, f: Callable[[int, A], B]) -> Cons[B] | None:
    if l is None:
        return None
    first = Cons(f(0, l.head), None)
    last = first
    i = 1
    l = l.tail
    while l is not None:
        c = Cons(f(i, l.head), None)
        last.tail = c
        last = c
        i += 1
        l = l.tail
    return first


def list_map2[A, B, C](l: Cons[A] | None, m: Cons[B] | None, f: Callable[[A, B], C]) -> Cons[C] | None:
    first: Cons[C] | None = None
    if l is not None and m is not None:
        first = Cons(f(l.head, m.head), None)
        last = first
        l = l.tail
        m = m.tail
        while l is not None and m is not None:
            c = Cons(f(l.head, m.head), None)
            last.tail = c
            last = c
            l = l.tail
            m = m.tail
    if l is not None or m is not None:
        raise InvalidArgument(b"List.map2")
    return first


def list_iter[A](l: Cons[A] | None, f: Callable[[A], None]) -> None:
    while l is not None:
        f(l.head)
        l = l.tail


def list_iteri[A](l: Cons[A] | None, f: Callable[[int, A], None]) -> None:
    i = 0
    while l is not None:
        f(i, l.head)
        i += 1
        l = l.tail


def list_iter2[A, B](l: Cons[A] | None, m: Cons[B] | None, f: Callable[[A, B], None]) -> None:
    while l is not None and m is not None:
        f(l.head, m.head)
        l = l.tail
        m = m.tail
    if l is not None or m is not None:
        raise InvalidArgument(b"List.iter2")


def list_fold_left[A, B](a: A, l: Cons[B] | None, f: Callable[[A, B], A]) -> A:
    while l is not None:
        a = f(a, l.head)
        l = l.tail
    return a


def list_fold_right[A, B](l: Cons[A] | None, b: B, f: Callable[[A, B], B]) -> B:
    m = list_rev(l)
    while m is not None:
        b = f(m.head, b)
        m = m.tail
    return b


def list_exists[A](l: Cons[A] | None, f: Callable[[A], bool]) -> bool:
    while l is not None:
        if f(l.head):
            return True
        l = l.tail
    return False


def list_for_all[A](l: Cons[A] | None, f: Callable[[A], bool]) -> bool:
    while l is not None:
        if not f(l.head):
            return False
        l = l.tail
    return True


def list_for_all2[A, B](l: Cons[A] | None, m: Cons[B] | None, f: Callable[[A, B], bool]) -> bool:
    while l is not None and m is not None:
        if not f(l.head, m.head):
            return False
        l = l.tail
        m = m.tail
    if l is not None or m is not None:
        raise InvalidArgument(b"List.for_all2")
    return True


def list_find_opt[A](l: Cons[A] | None, f: Callable[[A], bool]) -> Some[A] | None:
    while l is not None:
        if f(l.head):
            return Some(l.head)
        l = l.tail
    return None


def list_find[A](l: Cons[A] | None, f: Callable[[A], bool]) -> A:
    while l is not None:
        if f(l.head):
            return l.head
        l = l.tail
    raise NotFound()


def list_find_index[A](l: Cons[A] | None, f: Callable[[A], bool]) -> Some[int] | None:
    i = 0
    while l is not None:
        if f(l.head):
            return Some(i)
        i += 1
        l = l.tail
    return None


def list_find_map[A, B](l: Cons[A] | None, f: Callable[[A], Some[B] | None]) -> Some[B] | None:
    while l is not None:
        r = f(l.head)
        if r is not None:
            return r
        l = l.tail
    return None


def list_filter[A](l: Cons[A] | None, f: Callable[[A], bool]) -> Cons[A] | None:
    while l is not None and not f(l.head):
        l = l.tail
    if l is None:
        return None
    first = Cons(l.head, None)
    last = first
    l = l.tail
    while l is not None:
        if f(l.head):
            c = Cons(l.head, None)
            last.tail = c
            last = c
        l = l.tail
    return first


def list_drop[A](n: int, l: Cons[A] | None) -> Cons[A] | None:
    while n > 0 and l is not None:
        l = l.tail
        n -= 1
    return l


def list_filteri[A](l: Cons[A] | None, f: Callable[[int, A], bool]) -> Cons[A] | None:
    r: Cons[A] | None = None
    i = 0
    while l is not None:
        if f(i, l.head):
            r = Cons(l.head, r)
        i += 1
        l = l.tail
    return list_rev(r)


def list_filter_map[A, B](l: Cons[A] | None, f: Callable[[A], Some[B] | None]) -> Cons[B] | None:
    first: Cons[B] | None = None
    last: Cons[B] | None = None
    while l is not None:
        x = f(l.head)
        if x is not None:
            c = Cons(x.v, None)
            if last is None:
                first = c
            else:
                last.tail = c
            last = c
        l = l.tail
    return first


def list_concat_map[A, B](l: Cons[A] | None, f: Callable[[A], Cons[B] | None]) -> Cons[B] | None:
    first: Cons[B] | None = None
    last: Cons[B] | None = None
    while l is not None:
        m = f(l.head)
        l = l.tail
        if l is None and last is None:
            return m
        while m is not None:
            c = Cons(m.head, None)
            if last is None:
                first = c
            else:
                last.tail = c
            last = c
            m = m.tail
    return first


def list_concat[A](l: Cons[Cons[A] | None] | None) -> Cons[A] | None:
    first: Cons[A] | None = None
    last: Cons[A] | None = None
    while l is not None:
        m = l.head
        l = l.tail
        if l is None and last is None:
            return m
        while m is not None:
            c = Cons(m.head, None)
            if last is None:
                first = c
            else:
                last.tail = c
            last = c
            m = m.tail
    return first


def list_partition[A](l: Cons[A] | None, f: Callable[[A], bool]) -> tuple[Cons[A] | None, Cons[A] | None]:
    yes: Cons[A] | None = None
    no: Cons[A] | None = None
    while l is not None:
        if f(l.head):
            yes = Cons(l.head, yes)
        else:
            no = Cons(l.head, no)
        l = l.tail
    return (list_rev(yes), list_rev(no))


def list_combine[A, B](l: Cons[A] | None, m: Cons[B] | None) -> Cons[tuple[A, B]] | None:
    first: Cons[tuple[A, B]] | None = None
    if l is not None and m is not None:
        first = Cons((l.head, m.head), None)
        last = first
        l = l.tail
        m = m.tail
        while l is not None and m is not None:
            c = Cons((l.head, m.head), None)
            last.tail = c
            last = c
            l = l.tail
            m = m.tail
    if l is not None or m is not None:
        raise InvalidArgument(b"List.combine")
    return first


def list_split[A, B](l: Cons[tuple[A, B]] | None) -> tuple[Cons[A] | None, Cons[B] | None]:
    a: Cons[A] | None = None
    b: Cons[B] | None = None
    while l is not None:
        x, y = l.head
        a = Cons(x, a)
        b = Cons(y, b)
        l = l.tail
    return (list_rev(a), list_rev(b))


def list_assoc_opt[A, B](l: Cons[tuple[A, B]] | None, is_key: Callable[[A], bool]) -> Some[B] | None:
    while l is not None:
        a, b = l.head
        if is_key(a):
            return Some(b)
        l = l.tail
    return None


def list_assoc[A, B](l: Cons[tuple[A, B]] | None, is_key: Callable[[A], bool]) -> B:
    while l is not None:
        a, b = l.head
        if is_key(a):
            return b
        l = l.tail
    raise NotFound()


def list_mem_assoc[A, B](l: Cons[tuple[A, B]] | None, is_key: Callable[[A], bool]) -> bool:
    while l is not None:
        if is_key(l.head[0]):
            return True
        l = l.tail
    return False


# The same of integers and of strings, which need no function to compare them


def list_mem_int(l: Cons[int] | None, x: int) -> bool:
    while l is not None:
        if l.head == x:
            return True
        l = l.tail
    return False


def list_assoc_opt_int[B](l: Cons[tuple[int, B]] | None, x: int) -> Some[B] | None:
    while l is not None:
        if l.head[0] == x:
            return Some(l.head[1])
        l = l.tail
    return None


def list_assoc_int[B](l: Cons[tuple[int, B]] | None, x: int) -> B:
    while l is not None:
        if l.head[0] == x:
            return l.head[1]
        l = l.tail
    raise NotFound()


def list_mem_assoc_int[B](l: Cons[tuple[int, B]] | None, x: int) -> bool:
    while l is not None:
        if l.head[0] == x:
            return True
        l = l.tail
    return False


def list_remove_assoc_int[B](l: Cons[tuple[int, B]] | None, x: int) -> Cons[tuple[int, B]] | None:
    return list_remove_assoc(l, lambda y: y == x)


def list_sort_int(l: Cons[int] | None) -> Cons[int] | None:
    a = array_of_list(l)
    a.sort()
    return of_array(a)


def list_sort_uniq_int(l: Cons[int] | None) -> Cons[int] | None:
    if l is None or l.tail is None:
        return l
    a = array_of_list(l)
    a.sort()
    r: Cons[int] | None = None
    for x in reversed(a):
        if r is None or r.head != x:
            r = Cons(x, r)
    return r


def list_mem_text(l: Cons[bytes] | None, x: bytes) -> bool:
    while l is not None:
        if l.head == x:
            return True
        l = l.tail
    return False


def list_assoc_opt_text[B](l: Cons[tuple[bytes, B]] | None, x: bytes) -> Some[B] | None:
    while l is not None:
        if l.head[0] == x:
            return Some(l.head[1])
        l = l.tail
    return None


def list_assoc_text[B](l: Cons[tuple[bytes, B]] | None, x: bytes) -> B:
    while l is not None:
        if l.head[0] == x:
            return l.head[1]
        l = l.tail
    raise NotFound()


def list_mem_assoc_text[B](l: Cons[tuple[bytes, B]] | None, x: bytes) -> bool:
    while l is not None:
        if l.head[0] == x:
            return True
        l = l.tail
    return False


def list_remove_assoc_text[B](l: Cons[tuple[bytes, B]] | None, x: bytes) -> Cons[tuple[bytes, B]] | None:
    return list_remove_assoc(l, lambda y: y == x)


def list_sort_text(l: Cons[bytes] | None) -> Cons[bytes] | None:
    return list_sort(l, compare_bytes)


def list_sort_uniq_text(l: Cons[bytes] | None) -> Cons[bytes] | None:
    if l is None or l.tail is None:
        return l
    return list_sort_uniq(l, compare_bytes)


def _sorted[A](a: list[A], compare: Callable[[A, A], int]) -> list[A]:
    """A merge sort, as OCaml's: equal ones keep their order. (Runs of 8 by insertion, then merged from one list to
    another and back.)"""
    n = len(a)
    if n <= 1:
        return a
    x = a[:]
    lo = 0
    while lo < n:
        hi = min(lo + 8, n)
        for i in range(lo + 1, hi):
            v = x[i]
            j = i
            while j > lo and compare(x[j - 1], v) > 0:
                x[j] = x[j - 1]
                j -= 1
            x[j] = v
        lo = hi
    width = 8
    while width < n:
        y: list[A] = []
        lo = 0
        while lo < n:
            i = lo
            mid = min(lo + width, n)
            j = mid
            hi = min(mid + width, n)
            while i < mid and j < hi:
                if compare(x[i], x[j]) <= 0:
                    y.append(x[i])
                    i += 1
                else:
                    y.append(x[j])
                    j += 1
            while i < mid:
                y.append(x[i])
                i += 1
            while j < hi:
                y.append(x[j])
                j += 1
            lo = hi
        x = y
        width *= 2
    return x


def list_sort[A](l: Cons[A] | None, compare: Callable[[A, A], int]) -> Cons[A] | None:
    return of_array(_sorted(array_of_list(l), compare))


def list_stable_sort[A](l: Cons[A] | None, compare: Callable[[A, A], int]) -> Cons[A] | None:
    return list_sort(l, compare)


def list_sort_uniq[A](l: Cons[A] | None, compare: Callable[[A, A], int]) -> Cons[A] | None:
    r: Cons[A] | None = None
    for x in reversed(_sorted(array_of_list(l), compare)):
        if r is not None and compare(x, r.head) == 0:
            r = r.tail
        r = Cons(x, r)
    return r


# -- arrays --------------------------------------------------------------------


def array_of_list[A](l: Cons[A] | None) -> list[A]:
    r: list[A] = []
    while l is not None:
        r.append(l.head)
        l = l.tail
    return r


def array_to_list[A](a: list[A]) -> Cons[A] | None:
    return of_array(a)


def array_sub[A](a: list[A], start: int, n: int) -> list[A]:
    if start < 0 or n < 0 or start + n > len(a):
        raise InvalidArgument(b"Array.sub")
    return a[start : start + n]


def array_append[A](a: list[A], b: list[A]) -> list[A]:
    return a + b


def array_concat[A](l: Cons[list[A]] | None) -> list[A]:
    r: list[A] = []
    while l is not None:
        r.extend(l.head)
        l = l.tail
    return r


def array_make_matrix[A](n: int, m: int, x: A) -> list[list[A]]:
    return [[x] * m for _ in range(n)]


def array_copy[A](a: list[A]) -> list[A]:
    return a[:]


def array_map[A, B](a: list[A], f: Callable[[A], B]) -> list[B]:
    return [f(x) for x in a]


def array_init[A](n: int, f: Callable[[int], A]) -> list[A]:
    return [f(i) for i in range(n)]


def array_iter[A](a: list[A], f: Callable[[A], None]) -> None:
    for x in a:
        f(x)


def array_iteri[A](a: list[A], f: Callable[[int, A], None]) -> None:
    for i in range(len(a)):
        f(i, a[i])


def array_blit[A](a: list[A], i: int, b: list[A], j: int, n: int) -> None:
    if n < 0 or i < 0 or j < 0 or i + n > len(a) or j + n > len(b):
        raise InvalidArgument(b"Array.blit")
    b[j : j + n] = a[i : i + n]


def array_fold_left[A, B](a: A, l: list[B], f: Callable[[A, B], A]) -> A:
    for x in l:
        a = f(a, x)
    return a


# -- hash tables ---------------------------------------------------------------
#
# OCaml 5.3's Hashtbl.t (stdlib/hashtbl.ml): an array of buckets, each a chain of bindings, the newest first. A key
# is hashed with Hashtbl.hash (caml_hash, runtime/hash.c), so that the bucket a binding goes to, the order iteration
# gives, and when the table grows are OCaml's. The key's text [kt], made by the translator, is no longer needed.


@dataclass(slots=True)
class Binding[K, V]:
    """A binding, and the next of its bucket. The hash places it (its low 30 bits, which are OCaml's); the hash and the
    text (bytes, which a key of any type is written as) say whether a key is the one looked for; the key itself is what
    iteration gives back."""

    key: K
    hash: int
    text: bytes
    value: V
    next: Binding[K, V] | None


@dataclass(slots=True)
class Hashtbl[K, V]:
    """OCaml 5.3's table: count bindings, the bucket array, and the size it started at."""

    count: int
    buckets: list[Binding[K, V] | None]
    initial_size: int
    walks: int = 0   # the walks (iter, fold) under way: they go on over the chains they started on


def _power_2_above(x: int, n: int) -> int:
    if x >= n:
        return x
    if x * 2 > 0x3FFFFFFFFFFFFFFF:
        return x
    return _power_2_above(x * 2, n)


def hashtbl_size(n: int) -> int:
    """Hashtbl.create n: the bucket array has power_2_above 16 n entries"""
    return _power_2_above(16, n)


def int_key(n: int) -> int:
    """The hash of a table's integer key: OCaml's 30 bits, and above them the integer, so that no text is needed"""
    if -0x80000000 <= n <= 0x7FFFFFFF:
        t = 2 * n + 1
        return _hash_final(_hash_mix(0, (t >> 32 ^ t >> 63 ^ t) & 0xFFFFFFFF)) | (n & 0xFFFFFFFF) << 30
    return hash_int(n) | (n & 0xFFFFFFFF) << 30


def int_key_text(n: int) -> bytes:
    """The text beside int_key: only for an integer that does not fit there"""
    return b"" if -0x80000000 <= n <= 0x7FFFFFFF else string_of_int(n)


def _hashtbl_entry[K, V](t: Hashtbl[K, V], h: int, kt: bytes) -> Binding[K, V] | None:
    e = t.buckets[h & (len(t.buckets) - 1)]
    while e is not None:
        if e.hash == h and e.text == kt:
            return e
        e = e.next
    return None


def _hashtbl_resize[K, V](t: Hashtbl[K, V]) -> None:
    """OCaml's resize: twice the buckets, the old chains appended in order, so newest first stays. (A walk under way goes
    on over the old chains, which are copied then.)"""
    nsize = len(t.buckets) * 2
    if nsize >= 0x3FFFFFFFFFFFFFFF:
        return
    ndata: list[Binding[K, V] | None] = [None] * nsize
    ends: list[Binding[K, V] | None] = [None] * nsize
    for b in t.buckets:
        e = b
        while e is not None:
            after = e.next
            c = e if t.walks == 0 else Binding(e.key, e.hash, e.text, e.value, None)
            c.next = None
            i = c.hash & (nsize - 1)
            last = ends[i]
            if last is None:
                ndata[i] = c
            else:
                last.next = c
            ends[i] = c
            e = after
    t.buckets = ndata


def _hashtbl_put[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes, v: V) -> None:
    i = h & (len(t.buckets) - 1)
    t.buckets[i] = Binding(k, h, kt, v, t.buckets[i])
    t.count += 1
    if t.count > len(t.buckets) * 2:
        _hashtbl_resize(t)


def hashtbl_add[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes, v: V) -> None:
    _hashtbl_put(t, k, h, kt, v)


def hashtbl_replace[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes, v: V) -> None:
    e = _hashtbl_entry(t, h, kt)
    if e is None:
        _hashtbl_put(t, k, h, kt, v)
    else:
        e.key = k
        e.value = v


def hashtbl_remove[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> None:
    i = h & (len(t.buckets) - 1)
    before: Binding[K, V] | None = None
    e = t.buckets[i]
    while e is not None:
        if e.hash == h and e.text == kt:
            if before is None:
                t.buckets[i] = e.next
            else:
                before.next = e.next
            t.count -= 1
            return
        before = e
        e = e.next


def hashtbl_mem[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> bool:
    return _hashtbl_entry(t, h, kt) is not None


def hashtbl_find[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> V:
    e = _hashtbl_entry(t, h, kt)
    if e is None:
        raise NotFound()
    return e.value


def hashtbl_find_opt[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> Some[V] | None:
    e = _hashtbl_entry(t, h, kt)
    return Some(e.value) if e is not None else None


def hashtbl_find_all[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> Cons[V] | None:
    out: list[V] = []
    e = t.buckets[h & (len(t.buckets) - 1)]
    while e is not None:
        if e.hash == h and e.text == kt:
            out.append(e.value)
        e = e.next
    return of_array(out)


# The same for keys that have no text: [same] says whether two are one key


def _hashtbl_entry_by[K, V](t: Hashtbl[K, V], k: K, h: int, same: Callable[[K, K], bool]) -> Binding[K, V] | None:
    e = t.buckets[h & (len(t.buckets) - 1)]
    while e is not None:
        if e.hash == h and same(e.key, k):
            return e
        e = e.next
    return None


def hashtbl_replace_by[K, V](t: Hashtbl[K, V], k: K, h: int, same: Callable[[K, K], bool], v: V) -> None:
    e = _hashtbl_entry_by(t, k, h, same)
    if e is None:
        _hashtbl_put(t, k, h, b"", v)
    else:
        e.key = k
        e.value = v


def hashtbl_remove_by[K, V](t: Hashtbl[K, V], k: K, h: int, same: Callable[[K, K], bool]) -> None:
    i = h & (len(t.buckets) - 1)
    before: Binding[K, V] | None = None
    e = t.buckets[i]
    while e is not None:
        if e.hash == h and same(e.key, k):
            if before is None:
                t.buckets[i] = e.next
            else:
                before.next = e.next
            t.count -= 1
            return
        before = e
        e = e.next


def hashtbl_mem_by[K, V](t: Hashtbl[K, V], k: K, h: int, same: Callable[[K, K], bool]) -> bool:
    return _hashtbl_entry_by(t, k, h, same) is not None


def hashtbl_find_by[K, V](t: Hashtbl[K, V], k: K, h: int, same: Callable[[K, K], bool]) -> V:
    e = _hashtbl_entry_by(t, k, h, same)
    if e is None:
        raise NotFound()
    return e.value


def hashtbl_find_opt_by[K, V](t: Hashtbl[K, V], k: K, h: int, same: Callable[[K, K], bool]) -> Some[V] | None:
    e = _hashtbl_entry_by(t, k, h, same)
    return Some(e.value) if e is not None else None


def hashtbl_find_all_by[K, V](t: Hashtbl[K, V], k: K, h: int, same: Callable[[K, K], bool]) -> Cons[V] | None:
    out: list[V] = []
    e = t.buckets[h & (len(t.buckets) - 1)]
    while e is not None:
        if e.hash == h and same(e.key, k):
            out.append(e.value)
        e = e.next
    return of_array(out)


def hashtbl_length[K, V](t: Hashtbl[K, V]) -> int:
    return t.count


def hashtbl_clear[K, V](t: Hashtbl[K, V]) -> None:
    """OCaml's clear: the same bucket array, emptied"""
    if t.count > 0:
        t.count = 0
        for i in range(len(t.buckets)):
            t.buckets[i] = None


def hashtbl_reset[K, V](t: Hashtbl[K, V]) -> None:
    """OCaml's reset: back to a bucket array of initial_size entries"""
    if len(t.buckets) == t.initial_size:
        hashtbl_clear(t)
    else:
        t.count = 0
        empty: list[Binding[K, V] | None] = [None] * t.initial_size
        t.buckets = empty


def _hashtbl_chain[K, V](e: Binding[K, V] | None) -> Binding[K, V] | None:
    """A copy of a bucket"""
    if e is None:
        return None
    first = Binding(e.key, e.hash, e.text, e.value, None)
    last = first
    e = e.next
    while e is not None:
        c = Binding(e.key, e.hash, e.text, e.value, None)
        last.next = c
        last = c
        e = e.next
    return first


def hashtbl_copy[K, V](t: Hashtbl[K, V]) -> Hashtbl[K, V]:
    return Hashtbl[K, V](t.count, [_hashtbl_chain(b) for b in t.buckets], t.initial_size)


def _hashtbl_entries[K, V](t: Hashtbl[K, V]) -> list[Binding[K, V]]:
    out: list[Binding[K, V]] = []
    for b in t.buckets:
        e = b
        while e is not None:
            out.append(e)
            e = e.next
    return out


def hashtbl_iter[K, V](t: Hashtbl[K, V], f: Callable[[K, V], None]) -> None:
    """OCaml's iter: the bucket array and the chains as they were when the walk comes to them"""
    t.walks += 1
    for b in t.buckets:
        e = b
        while e is not None:
            after = e.next
            f(e.key, e.value)
            e = after
    t.walks -= 1


def hashtbl_fold[K, V, A](t: Hashtbl[K, V], a: A, f: Callable[[K, V, A], A]) -> A:
    t.walks += 1
    for b in t.buckets:
        e = b
        while e is not None:
            after = e.next
            a = f(e.key, e.value, a)
            e = after
    t.walks -= 1
    return a


def hashtbl_filter_map_inplace[K, V](t: Hashtbl[K, V], f: Callable[[K, V], Some[V] | None]) -> None:
    d = t.buckets
    i = 0
    while i < len(d):
        first: Binding[K, V] | None = None
        last: Binding[K, V] | None = None
        e = d[i]
        while e is not None:
            after = e.next
            r = f(e.key, e.value)
            if r is not None:
                e.value = r.v
                if last is None:
                    first = e
                else:
                    last.next = e
                last = e
            else:
                t.count -= 1
            e = after
        if last is not None:
            last.next = None
        d[i] = first
        i += 1


def hashtbl_to_seq_values[K, V](t: Hashtbl[K, V]) -> Cons[V] | None:
    return of_array([e.value for e in _hashtbl_entries(t)])


def hashtbl_to_seq_keys[K, V](t: Hashtbl[K, V]) -> Cons[K] | None:
    return of_array([e.key for e in _hashtbl_entries(t)])


def hashtbl_to_seq[K, V](t: Hashtbl[K, V]) -> Cons[tuple[K, V]] | None:
    return of_array([(e.key, e.value) for e in _hashtbl_entries(t)])


# -- Set.Make, Map.Make and Hashtbl.Make ----------------------------------------
#
# A set and a map are sorted Python lists, ordered by the comparison their element or key type gives; a functor's
# hash table keeps the hash and the equality its argument module gave, and walks its buckets in hashtbl.ml's order.


def _sequence[A](l: Cons[A] | None) -> list[A]:
    out: list[A] = []
    while l is not None:
        out.append(l.head)
        l = l.tail
    return out


def _set_index[A](s: list[A], x: A, cmp: Callable[[A, A], int]) -> tuple[int, bool]:
    lo, hi = 0, len(s)
    while lo < hi:
        mid = (lo + hi) // 2
        c = cmp(s[mid], x)
        if c == 0:
            return mid, True
        if c < 0:
            lo = mid + 1
        else:
            hi = mid
    return lo, False


def set_singleton[A](x: A) -> list[A]:
    return [x]


def set_add[A](s: list[A], x: A, cmp: Callable[[A, A], int]) -> list[A]:
    i, found = _set_index(s, x, cmp)
    if found:
        return s
    r = s.copy()
    r.insert(i, x)
    return r


def set_remove[A](s: list[A], x: A, cmp: Callable[[A, A], int]) -> list[A]:
    i, found = _set_index(s, x, cmp)
    if not found:
        return s
    r = s.copy()
    del r[i]
    return r


def set_mem[A](s: list[A], x: A, cmp: Callable[[A, A], int]) -> bool:
    return _set_index(s, x, cmp)[1]


def set_is_empty[A](s: list[A]) -> bool:
    return len(s) == 0


def set_cardinal[A](s: list[A]) -> int:
    return len(s)


def set_of_list[A](l: Cons[A] | None, cmp: Callable[[A, A], int]) -> list[A]:
    a = _sorted(_sequence(l), cmp)
    out = []
    for x in a:
        if not out or cmp(out[-1], x) != 0:
            out.append(x)
    return out


def set_elements[A](s: list[A]) -> Cons[A] | None:
    return of_array(s)


def set_union[A](a: list[A], b: list[A], cmp: Callable[[A, A], int]) -> list[A]:
    out = []
    i = j = 0
    while i < len(a) and j < len(b):
        c = cmp(a[i], b[j])
        if c < 0:
            out.append(a[i]); i += 1
        elif c > 0:
            out.append(b[j]); j += 1
        else:
            out.append(a[i]); i += 1; j += 1
    out.extend(a[i:])
    out.extend(b[j:])
    return out


def set_inter[A](a: list[A], b: list[A], cmp: Callable[[A, A], int]) -> list[A]:
    out = []
    i = j = 0
    while i < len(a) and j < len(b):
        c = cmp(a[i], b[j])
        if c < 0:
            i += 1
        elif c > 0:
            j += 1
        else:
            out.append(a[i]); i += 1; j += 1
    return out


def set_diff[A](a: list[A], b: list[A], cmp: Callable[[A, A], int]) -> list[A]:
    out = []
    i = j = 0
    while i < len(a) and j < len(b):
        c = cmp(a[i], b[j])
        if c < 0:
            out.append(a[i]); i += 1
        elif c > 0:
            j += 1
        else:
            i += 1; j += 1
    out.extend(a[i:])
    return out


def set_equal[A](a: list[A], b: list[A], cmp: Callable[[A, A], int]) -> bool:
    return len(a) == len(b) and all(cmp(x, y) == 0 for x, y in zip(a, b))


def set_compare[A](a: list[A], b: list[A], cmp: Callable[[A, A], int]) -> int:
    for x, y in zip(a, b):
        c = cmp(x, y)
        if c != 0:
            return c
    return compare_int(len(a), len(b))


def set_subset[A](a: list[A], b: list[A], cmp: Callable[[A, A], int]) -> bool:
    i = j = 0
    while i < len(a):
        if j >= len(b) or cmp(a[i], b[j]) < 0:
            return False
        if cmp(a[i], b[j]) == 0:
            i += 1
        j += 1
    return True


def set_disjoint[A](a: list[A], b: list[A], cmp: Callable[[A, A], int]) -> bool:
    i = j = 0
    while i < len(a) and j < len(b):
        c = cmp(a[i], b[j])
        if c == 0:
            return False
        if c < 0:
            i += 1
        else:
            j += 1
    return True


def set_min_elt[A](s: list[A]) -> A:
    if not s:
        raise NotFound()
    return s[0]


def set_min_elt_opt[A](s: list[A]) -> Some[A] | None:
    return Some(s[0]) if s else None


def set_max_elt[A](s: list[A]) -> A:
    if not s:
        raise NotFound()
    return s[-1]


def set_max_elt_opt[A](s: list[A]) -> Some[A] | None:
    return Some(s[-1]) if s else None


def set_choose[A](s: list[A]) -> A:
    if not s:
        raise NotFound()
    return s[0]


def set_fold[A, B](s: list[A], a: B, f: Callable[[A, B], B], cmp: Callable[[A, A], int]) -> B:
    for x in s:
        a = f(x, a)
    return a


def set_iter[A](s: list[A], f: Callable[[A], None], cmp: Callable[[A, A], int]) -> None:
    for x in s:
        f(x)


def set_filter[A](s: list[A], f: Callable[[A], bool], cmp: Callable[[A, A], int]) -> list[A]:
    return [x for x in s if f(x)]


def set_for_all[A](s: list[A], f: Callable[[A], bool], cmp: Callable[[A, A], int]) -> bool:
    return all(f(x) for x in s)


def set_exists[A](s: list[A], f: Callable[[A], bool], cmp: Callable[[A, A], int]) -> bool:
    return any(f(x) for x in s)


def set_partition[A](s: list[A], f: Callable[[A], bool], cmp: Callable[[A, A], int]) -> tuple[list[A], list[A]]:
    yes: list[A] = []
    no: list[A] = []
    for x in s:
        (yes if f(x) else no).append(x)
    return (yes, no)


def set_find_first[A](s: list[A], f: Callable[[A], bool], cmp: Callable[[A, A], int]) -> A:
    for x in s:
        if f(x):
            return x
    raise NotFound()


def set_find_first_opt[A](s: list[A], f: Callable[[A], bool], cmp: Callable[[A, A], int]) -> Some[A] | None:
    for x in s:
        if f(x):
            return Some(x)
    return None


def set_find_last[A](s: list[A], f: Callable[[A], bool], cmp: Callable[[A, A], int]) -> A:
    for x in reversed(s):
        if f(x):
            return x
    raise NotFound()


def set_find_last_opt[A](s: list[A], f: Callable[[A], bool], cmp: Callable[[A, A], int]) -> Some[A] | None:
    for x in reversed(s):
        if f(x):
            return Some(x)
    return None


def set_split[A](x: A, s: list[A], cmp: Callable[[A, A], int]) -> tuple[list[A], bool, list[A]]:
    i, found = _set_index(s, x, cmp)
    return (s[:i], found, s[i + 1:] if found else s[i:])


def set_map[A](s: list[A], f: Callable[[A], A], cmp: Callable[[A, A], int]) -> list[A]:
    return set_of_list(of_array([f(x) for x in s]), cmp)


def set_mapi[A](s: list[A], f: Callable[[int, A], A], cmp: Callable[[A, A], int]) -> list[A]:
    return set_of_list(of_array([f(i, x) for i, x in enumerate(s)]), cmp)


def set_filter_map[A](s: list[A], f: Callable[[A], Some[A] | None], cmp: Callable[[A, A], int]) -> list[A]:
    out = []
    for x in s:
        r = f(x)
        if isinstance(r, Some):
            out.append(r.v)
    return set_of_list(of_array(out), cmp)


def set_concat[A](ll: Cons[Cons[A] | None] | None, cmp: Callable[[A, A], int]) -> list[A]:
    a: list[A] = []
    for s in _sequence(ll):
        while isinstance(s, Cons):
            a.append(s.head)
            s = s.tail
    return set_of_list(of_array(a), cmp)


def _map_index[K, V](m: list[tuple[K, V]], k: K, cmp: Callable[[K, K], int]) -> tuple[int, bool]:
    lo, hi = 0, len(m)
    while lo < hi:
        mid = (lo + hi) // 2
        c = cmp(m[mid][0], k)
        if c == 0:
            return mid, True
        if c < 0:
            lo = mid + 1
        else:
            hi = mid
    return lo, False


def map_singleton[K, V](k: K, v: V) -> list[tuple[K, V]]:
    return [(k, v)]


def map_add[K, V](k: K, v: V, m: list[tuple[K, V]], cmp: Callable[[K, K], int]) -> list[tuple[K, V]]:
    i, found = _map_index(m, k, cmp)
    r = m.copy()
    if found:
        r[i] = (k, v)
    else:
        r.insert(i, (k, v))
    return r


def map_remove[K, V](k: K, m: list[tuple[K, V]], cmp: Callable[[K, K], int]) -> list[tuple[K, V]]:
    i, found = _map_index(m, k, cmp)
    if not found:
        return m
    r = m.copy()
    del r[i]
    return r


def map_mem[K, V](k: K, m: list[tuple[K, V]], cmp: Callable[[K, K], int]) -> bool:
    return _map_index(m, k, cmp)[1]


def map_find[K, V](k: K, m: list[tuple[K, V]], cmp: Callable[[K, K], int]) -> V:
    i, found = _map_index(m, k, cmp)
    if not found:
        raise NotFound()
    return m[i][1]


def map_find_opt[K, V](k: K, m: list[tuple[K, V]], cmp: Callable[[K, K], int]) -> Some[V] | None:
    i, found = _map_index(m, k, cmp)
    return Some(m[i][1]) if found else None


def map_is_empty[K, V](m: list[tuple[K, V]]) -> bool:
    return len(m) == 0


def map_cardinal[K, V](m: list[tuple[K, V]]) -> int:
    return len(m)


def map_bindings[K, V](m: list[tuple[K, V]]) -> Cons[tuple[K, V]] | None:
    return of_array(list(m))


def map_to_list[K, V](m: list[tuple[K, V]]) -> Cons[tuple[K, V]] | None:
    return of_array(list(m))


def map_keys[K, V](m: list[tuple[K, V]]) -> Cons[K] | None:
    return of_array([k for k, _ in m])


def map_values[K, V](m: list[tuple[K, V]]) -> Cons[V] | None:
    return of_array([v for _, v in m])


def map_min_binding[K, V](m: list[tuple[K, V]]) -> tuple[K, V]:
    if not m:
        raise NotFound()
    return m[0]


def map_min_binding_opt[K, V](m: list[tuple[K, V]]) -> Some[tuple[K, V]] | None:
    return Some(m[0]) if m else None


def map_max_binding[K, V](m: list[tuple[K, V]]) -> tuple[K, V]:
    if not m:
        raise NotFound()
    return m[-1]


def map_max_binding_opt[K, V](m: list[tuple[K, V]]) -> Some[tuple[K, V]] | None:
    return Some(m[-1]) if m else None


def map_choose[K, V](m: list[tuple[K, V]]) -> tuple[K, V]:
    if not m:
        raise NotFound()
    return m[0]


def map_choose_opt[K, V](m: list[tuple[K, V]]) -> Some[tuple[K, V]] | None:
    return Some(m[0]) if m else None


def map_of_list[K, V](l: Cons[tuple[K, V]] | None, cmp: Callable[[K, K], int]) -> list[tuple[K, V]]:
    a = _sorted(_sequence(l), lambda p, q: cmp(p[0], q[0]))
    out: list[tuple[K, V]] = []
    for p in a:
        if out and cmp(out[-1][0], p[0]) == 0:
            out[-1] = p
        else:
            out.append(p)
    return out


def map_iter[K, V](m: list[tuple[K, V]], f: Callable[[K, V], None], cmp: Callable[[K, K], int]) -> None:
    for k, v in m:
        f(k, v)


def map_fold[K, V, A](a: A, m: list[tuple[K, V]], f: Callable[[K, V, A], A], cmp: Callable[[K, K], int]) -> A:
    for k, v in m:
        a = f(k, v, a)
    return a


def map_filter[K, V](m: list[tuple[K, V]], f: Callable[[K, V], bool], cmp: Callable[[K, K], int]) -> list[tuple[K, V]]:
    return [(k, v) for k, v in m if f(k, v)]


def map_filter_map[K, V, W](m: list[tuple[K, V]], f: Callable[[K, V], Some[W] | None], cmp: Callable[[K, K], int]) -> list[tuple[K, W]]:
    out = []
    for k, v in m:
        r = f(k, v)
        if isinstance(r, Some):
            out.append((k, r.v))
    return out


def map_map[K, V, W](m: list[tuple[K, V]], f: Callable[[V], W], cmp: Callable[[K, K], int]) -> list[tuple[K, W]]:
    return [(k, f(v)) for k, v in m]


def map_mapi[K, V, W](m: list[tuple[K, V]], f: Callable[[K, V], W], cmp: Callable[[K, K], int]) -> list[tuple[K, W]]:
    return [(k, f(k, v)) for k, v in m]


def map_for_all[K, V](m: list[tuple[K, V]], f: Callable[[K, V], bool], cmp: Callable[[K, K], int]) -> bool:
    return all(f(k, v) for k, v in m)


def map_exists[K, V](m: list[tuple[K, V]], f: Callable[[K, V], bool], cmp: Callable[[K, K], int]) -> bool:
    return any(f(k, v) for k, v in m)


def map_find_first[K, V](m: list[tuple[K, V]], f: Callable[[K], bool], cmp: Callable[[K, K], int]) -> tuple[K, V]:
    for k, v in m:
        if f(k):
            return (k, v)
    raise NotFound()


def map_find_first_opt[K, V](m: list[tuple[K, V]], f: Callable[[K], bool], cmp: Callable[[K, K], int]) -> Some[tuple[K, V]] | None:
    for k, v in m:
        if f(k):
            return Some((k, v))
    return None


def map_find_last[K, V](m: list[tuple[K, V]], f: Callable[[K], bool], cmp: Callable[[K, K], int]) -> tuple[K, V]:
    for k, v in reversed(m):
        if f(k):
            return (k, v)
    raise NotFound()


def map_find_last_opt[K, V](m: list[tuple[K, V]], f: Callable[[K], bool], cmp: Callable[[K, K], int]) -> Some[tuple[K, V]] | None:
    for k, v in reversed(m):
        if f(k):
            return Some((k, v))
    return None


def map_partition[K, V](m: list[tuple[K, V]], f: Callable[[K, V], bool], cmp: Callable[[K, K], int]) -> tuple[list[tuple[K, V]], list[tuple[K, V]]]:
    yes: list[tuple[K, V]] = []
    no: list[tuple[K, V]] = []
    for k, v in m:
        (yes if f(k, v) else no).append((k, v))
    return (yes, no)


def map_split[K, V](k: K, m: list[tuple[K, V]], cmp: Callable[[K, K], int]) -> tuple[list[tuple[K, V]], Some[V] | None, list[tuple[K, V]]]:
    i, found = _map_index(m, k, cmp)
    return (m[:i], Some(m[i][1]) if found else None, m[i + 1:] if found else m[i:])


def map_merge[K, V1, V2, V3](m1: list[tuple[K, V1]], m2: list[tuple[K, V2]], f: Callable[[K, Some[V1] | None, Some[V2] | None], Some[V3] | None], cmp: Callable[[K, K], int]) -> list[tuple[K, V3]]:
    # (from the greatest key to the least: OCaml works out a node's right side, then its binding, then its left)
    out: list[tuple[K, V3]] = []
    i = len(m1) - 1
    j = len(m2) - 1
    while i >= 0 or j >= 0:
        c = -1 if i < 0 else 1 if j < 0 else cmp(m1[i][0], m2[j][0])
        if c > 0:
            k = m1[i][0]
            r = f(k, Some(m1[i][1]), None)
            i -= 1
        elif c < 0:
            k = m2[j][0]
            r = f(k, None, Some(m2[j][1]))
            j -= 1
        else:
            k = m1[i][0]
            r = f(k, Some(m1[i][1]), Some(m2[j][1]))
            i -= 1
            j -= 1
        if isinstance(r, Some):
            out.append((k, r.v))
    out.reverse()
    return out


def map_union[K, V](m1: list[tuple[K, V]], m2: list[tuple[K, V]], f: Callable[[K, V, V], Some[V] | None], cmp: Callable[[K, K], int]) -> list[tuple[K, V]]:
    """f, for a key in both maps, gives the binding or None; the others are kept as they are"""
    out = []
    i = j = 0
    while i < len(m1) and j < len(m2):
        c = cmp(m1[i][0], m2[j][0])
        if c < 0:
            out.append(m1[i]); i += 1
        elif c > 0:
            out.append(m2[j]); j += 1
        else:
            r = f(m1[i][0], m1[i][1], m2[j][1])
            if isinstance(r, Some):
                out.append((m1[i][0], r.v))
            i += 1
            j += 1
    out.extend(m1[i:])
    out.extend(m2[j:])
    return out


def map_update[K, V](k: K, m: list[tuple[K, V]], f: Callable[[Some[V] | None], Some[V] | None], cmp: Callable[[K, K], int]) -> list[tuple[K, V]]:
    i, found = _map_index(m, k, cmp)
    r = f(Some(m[i][1]) if found else None)
    if isinstance(r, Some):
        return m[:i] + [(k, r.v)] + (m[i + 1:] if found else m[i:])
    return m[:i] + m[i + 1:] if found else m


def map_equal[K, V](m1: list[tuple[K, V]], m2: list[tuple[K, V]], eq: Callable[[V, V], bool], cmp: Callable[[K, K], int]) -> bool:
    return len(m1) == len(m2) and all(cmp(k1, k2) == 0 and eq(v1, v2) for (k1, v1), (k2, v2) in zip(m1, m2))


def map_compare[K, V](m1: list[tuple[K, V]], m2: list[tuple[K, V]], cmp_value: Callable[[V, V], int], cmp_key: Callable[[K, K], int]) -> int:
    for (k1, v1), (k2, v2) in zip(m1, m2):
        c = cmp_key(k1, k2)
        if c != 0:
            return c
        c = cmp_value(v1, v2)
        if c != 0:
            return c
    return compare_int(len(m1), len(m2))


_HT_INITIAL_SIZE = 16


class Ht[K, V]:
    """A hash table of Hashtbl.Make: the hash and the equality its argument module gave, and OCaml 5.3's bucket
    array. The translator has no room for the size a create was given, so the array starts at 16 entries, which is
    what power_2_above 16 gives every size up to 16; a later resize follows hashtbl.ml."""

    __slots__ = ("hash", "equal", "table")

    def __init__(self, hash: Callable[[K], int], equal: Callable[[K, K], bool]) -> None:
        self.hash = hash
        self.equal = equal
        buckets: list[Binding[K, V] | None] = [None] * _HT_INITIAL_SIZE
        self.table = Hashtbl[K, V](0, buckets, _HT_INITIAL_SIZE)


def _ht_entry[K, V](t: Ht[K, V], k: K) -> Binding[K, V] | None:
    e = t.table.buckets[t.hash(k) & (len(t.table.buckets) - 1)]
    while e is not None:
        if t.equal(e.key, k):
            return e
        e = e.next
    return None


def ht_add[K, V](t: Ht[K, V], k: K, v: V) -> None:
    """Hashtbl.Make.add: prepended, even when the key is there (find_all gives the many)"""
    _hashtbl_put(t.table, k, t.hash(k), b"", v)


def ht_replace[K, V](t: Ht[K, V], k: K, v: V) -> None:
    e = _ht_entry(t, k)
    if e is None:
        ht_add(t, k, v)
    else:
        e.key = k
        e.value = v


def ht_remove[K, V](t: Ht[K, V], k: K) -> None:
    b = t.table.buckets
    i = t.hash(k) & (len(b) - 1)
    before: Binding[K, V] | None = None
    e = b[i]
    while e is not None:
        if t.equal(e.key, k):
            if before is None:
                b[i] = e.next
            else:
                before.next = e.next
            t.table.count -= 1
            return
        before = e
        e = e.next


def ht_mem[K, V](t: Ht[K, V], k: K) -> bool:
    return _ht_entry(t, k) is not None


def ht_find[K, V](t: Ht[K, V], k: K) -> V:
    e = _ht_entry(t, k)
    if e is None:
        raise NotFound()
    return e.value


def ht_find_opt[K, V](t: Ht[K, V], k: K) -> Some[V] | None:
    e = _ht_entry(t, k)
    return Some(e.value) if e is not None else None


def ht_find_all[K, V](t: Ht[K, V], k: K) -> Cons[V] | None:
    out: list[V] = []
    e = t.table.buckets[t.hash(k) & (len(t.table.buckets) - 1)]
    while e is not None:
        if t.equal(e.key, k):
            out.append(e.value)
        e = e.next
    return of_array(out)


def ht_length[K, V](t: Ht[K, V]) -> int:
    return t.table.count


def ht_clear[K, V](t: Ht[K, V]) -> None:
    hashtbl_clear(t.table)


def ht_reset[K, V](t: Ht[K, V]) -> None:
    hashtbl_reset(t.table)


def ht_copy[K, V](t: Ht[K, V]) -> Ht[K, V]:
    r: Ht[K, V] = Ht[K, V](t.hash, t.equal)
    r.table = hashtbl_copy(t.table)
    return r


def ht_iter[K, V](t: Ht[K, V], f: Callable[[K, V], None]) -> None:
    hashtbl_iter(t.table, f)


def ht_fold[K, V, A](t: Ht[K, V], a: A, f: Callable[[K, V, A], A]) -> A:
    return hashtbl_fold(t.table, a, f)


def ht_replace_seq[K, V](t: Ht[K, V], seq: Cons[tuple[K, V]] | None) -> None:
    while seq is not None:
        k, v = seq.head
        ht_replace(t, k, v)
        seq = seq.tail


def ht_add_seq[K, V](t: Ht[K, V], seq: Cons[tuple[K, V]] | None) -> None:
    while seq is not None:
        k, v = seq.head
        ht_add(t, k, v)
        seq = seq.tail


# -- physical equality and the hash of any value -------------------------------


def physical_equal(a, b) -> bool:
    """OCaml's ( == ): immediates by their value, the others by their identity"""
    if a is b:
        return True
    if isinstance(a, bool) and isinstance(b, bool):
        return a == b
    if isinstance(a, int) and isinstance(b, int) and not isinstance(a, bool) and not isinstance(b, bool):
        return a == b
    return False


def _hash_any(x, depth: int, seen: set[int]) -> int:
    if x is None:
        return 0
    if isinstance(x, bool):
        return 1 if x else 0
    if isinstance(x, int):
        return hash_int(x)
    if isinstance(x, float):
        return _hash_final(hash(repr(x)) & 0xFFFFFFFF)
    if isinstance(x, (bytes, bytearray)):
        return hash_bytes(bytes(x))
    if depth <= 0:
        return 0
    i = id(x)
    if i in seen:
        return 0
    seen.add(i)
    try:
        if isinstance(x, Cons):
            h = 0
            n = 0
            while isinstance(x, Cons) and depth > 0:
                h = _hash_mix(h, _hash_any(x.head, depth - 1, seen))
                x = x.tail
                n += 1
                depth -= 1
            return _hash_final(h ^ n & 0xFFFFFFFF)
        if isinstance(x, Some):
            return _hash_final(_hash_mix(0, _hash_any(x.v, depth - 1, seen)))
        if isinstance(x, (tuple, list)):
            h = 0
            for e in x:
                h = _hash_mix(h, _hash_any(e, depth - 1, seen))
            return _hash_final(h ^ len(x) & 0xFFFFFFFF)
        if hasattr(x, "__dataclass_fields__"):
            h = 0
            for name in x.__dataclass_fields__:
                h = _hash_mix(h, _hash_any(getattr(x, name), depth - 1, seen))
            return _hash_final(h)
        return _hash_final(hash(i) & 0xFFFFFFFF)
    finally:
        seen.discard(i)


def float_key(x: float) -> bytes:
    """A float in a key: -0.0 is 0.0 there, and nan itself, as compare has them"""
    return repr(x + 0.0).encode() + b","


def any_key(x: Any) -> bytes:
    """What says whether two keys of a type known only at run time (a generic function's) are the same. The text that the
    translator writes for a type it knows, but for a class's, which has its name"""
    if x is None:
        return b"-"
    if isinstance(x, bool):
        return b"1" if x else b"0"
    if isinstance(x, int):
        return string_of_int(x) + b","
    if isinstance(x, float):
        return float_key(x)
    if isinstance(x, bytes):
        return string_of_int(len(x)) + b":" + x
    if isinstance(x, bytearray):
        return string_of_int(len(x)) + b":" + bytes(x)
    if isinstance(x, Some):
        return b"+" + any_key(x.v)
    out = bytearray()
    if isinstance(x, Cons):
        while isinstance(x, Cons):
            out += b";" + any_key(x.head)
            x = x.tail
        return bytes(out) + b"."
    if isinstance(x, tuple):
        for e in x:
            out += any_key(e)
        return bytes(out)
    if isinstance(x, list):
        for e in x:
            out += b";" + any_key(e)
        return bytes(out) + b"]"
    if isinstance(x, Enum):
        return (type(x).__name__ + "." + x.name).encode() + b" "
    if hasattr(x, "__dataclass_fields__"):
        out += type(x).__name__.encode() + b"("
        for name in x.__dataclass_fields__:
            out += any_key(getattr(x, name))
        return bytes(out) + b")"
    raise InvalidArgument(b"compare: functional value")


def any_key_text(x: Any) -> bytes:
    """... and of a table's key: a string is its own"""
    return x if isinstance(x, bytes) else any_key(x)


def min_of[A](a: A, b: A, cmp: Callable[[A, A], int]) -> A:
    return a if cmp(a, b) <= 0 else b


def max_of[A](a: A, b: A, cmp: Callable[[A, A], int]) -> A:
    return a if cmp(a, b) >= 0 else b


def hash_any(x) -> int:
    return _hash_any(x, 10, set())


# -- suspensions ---------------------------------------------------------------


@dataclass(slots=True)
class Lazy[T]:
    f: Callable[[], T]
    v: Some[T] | None


def lazy_from_val[T](x: T) -> Lazy[T]:
    def again() -> T:
        return x

    return Lazy[T](again, Some[T](x))


def lazy_force[T](z: Lazy[T]) -> T:
    v = z.v
    if v is not None:
        return v.v
    x = z.f()
    z.v = Some(x)
    return x


# -- the rest ------------------------------------------------------------------


def int64_logand(a: int, b: int) -> int:
    return a & b


def int64_logor(a: int, b: int) -> int:
    return a | b


def int64_equal(a: int, b: int) -> bool:
    return a == b


def int64_compare(a: int, b: int) -> int:
    return compare_int(a, b)


def int64_wrap(n: int) -> int:
    """The low 64 bits, the highest of them the sign"""
    return (n & 0x7FFFFFFFFFFFFFFF) - ((n >> 63 & 1) << 63)


def format_unsigned64(flags: str, kind: str, n: int) -> bytes:
    """%Lu, %Lx, %LX, %Lo: the bits of an int64"""
    if n >= 0:
        return format(n, _format_spec(flags, kind)).encode()
    base = 10 if kind == "d" else 8 if kind == "o" else 16
    q = (n >> 1 & 0x7FFFFFFFFFFFFFFF) // (base // 2)
    text = format(q, kind) + format(int64_wrap(n - q * base), kind)
    return _fix_pad(flags, _leading_int(flags), text).encode()


def _leading_int(flags: str) -> int:
    """the width among printf's flags"""
    w = 0
    for c in flags:
        if "0" <= c <= "9":
            w = w * 10 + ord(c) - 48
    return w


def int64_add(a: int, b: int) -> int:
    return int64_wrap(a + b)


def int64_sub(a: int, b: int) -> int:
    return int64_wrap(a - b)


def int64_mul(a: int, b: int) -> int:
    return int64_wrap(a * b)


def int64_neg(a: int) -> int:
    return int64_wrap(-a)


def int64_to_string(a: int) -> bytes:
    return string_of_int(a)


def int64_shift_right_logical(a: int, n: int) -> int:
    return int64_wrap(a) if n == 0 else a >> n & (1 << (64 - n)) - 1


def int64_logxor(a: int, b: int) -> int:
    return a ^ b


def int64_lognot(a: int) -> int:
    return ~a


def int64_shift_left(a: int, n: int) -> int:
    return int64_wrap(a << n)


def int64_shift_right(a: int, n: int) -> int:
    return a >> n


def int64_rem(a: int, b: int) -> int:
    return int64_wrap(a - int64_div(a, b) * b)


def int64_div(a: int, b: int) -> int:
    q = a // b
    return int64_wrap(q + 1 if q < 0 and q * b != a else q)


def int64_min(a: int, b: int) -> int:
    return a if a < b else b


def int64_max(a: int, b: int) -> int:
    return a if a > b else b


def int64_of_int32(a: int) -> int:
    return a


def int64_of_string(s: bytes) -> int:
    r = _of_string(s, 64)
    if r is None:
        raise Failure(b"Int64.of_string")
    return r.v


def string_index_from(s: bytes, i: int, c: int) -> int:
    if i < 0 or i > len(s):
        raise InvalidArgument(b"String.index_from / Bytes.index_from")
    k = s.find(c, i)
    if k < 0:
        raise NotFound()
    return k


def string_rindex(s: bytes, c: int) -> int:
    k = _rfind(s, c)
    if k < 0:
        raise NotFound()
    return k


def _format_spec(flags: str, kind: str) -> str:
    """printf's flags, width and precision, as format() has them"""
    align = "<" if "-" in flags else ""
    return align + flags.replace("-", "") + kind


def format_d(flags: str, n: int) -> bytes:
    return format(n, _format_spec(flags, "d")).encode()


def format_x(flags: str, n: int) -> bytes:
    return format(n & 0x7FFFFFFFFFFFFFFF, _format_spec(flags, "x")).encode()


def _host_exponent(s: str) -> str:
    """The C library of this host writes an exponent of an e or g conversion with at least three digits on Windows
    ("1.5e+000") and two elsewhere ("1.5e+00"); Python writes two everywhere, so pad on Windows."""
    if os.name != "nt":
        return s
    i = 0
    n = len(s)
    while i < n and s[i] != "e" and s[i] != "E":
        i += 1
    if i >= n:
        return s
    j = i + 1
    if j < n and (s[j] == "+" or s[j] == "-"):
        j += 1
    k = j
    while k < n and "0" <= s[k] <= "9":
        k += 1
    digits = k - j
    return s[:j] + "0" * (3 - digits) + s[j:] if digits < 3 else s


def _ocaml_string_of_float(x: float) -> bytes:
    """OCaml's string_of_float: "%.12g", then a point where the text is only digits and signs ('1' is '1.';
    'inf' and 'nan' are left as they are)"""
    s = _host_exponent(format(x, ".12g"))
    digits = True
    for ch in s:
        if not ("0" <= ch <= "9" or ch == "-" or ch == "+"):
            digits = False
    if digits:
        s += "."
    return s.encode()


def _fix_pad(flags: str, width: int, s: str) -> str:
    """OCaml's fix_padding: the string [s] in a field of [width], left, space or zero padded. A zero pad goes
    after a sign, and after the 0x of a hexadecimal float."""
    if width <= len(s):
        return s
    pad = width - len(s)
    if "-" in flags:
        return s + " " * pad
    if "0" in flags:
        if len(s) > 0 and (s[0] == "+" or s[0] == "-" or s[0] == " "):
            return s[0] + "0" * pad + s[1:]
        if len(s) > 1 and s[0] == "0" and (s[1] == "x" or s[1] == "X"):
            return s[:2] + "0" * pad + s[2:]
        return "0" * pad + s
    return " " * pad + s


def _drop_zeros(s: str) -> str:
    j = len(s)
    while j > 0 and s[j - 1] == "0":
        j -= 1
    return s[:j]


def _host_g(x: float, prec: int, sign: str, upper: bool) -> str:
    """C's %g as this host's C library writes it. A precision above 17 significant digits (the most it converts)
    keeps 17 and pads or trims them: the digits of %e and %f are zero after the 17th, and %g's choice between the
    two forms still counts the precision asked for. [prec] below 0 is the default 6, and 0 is 1."""
    p = 6 if prec < 0 else 1 if prec == 0 else prec
    if p <= 17:
        s = _host_exponent(format(x, sign + "." + str(p) + "g"))
    else:
        if x == 0.0:
            s = "0"
        else:
            sci = format(abs(x), ".16e")
            k = 0
            while sci[k] != "e":
                k += 1
            mant = sci[:k]
            d = mant[0] + mant[2:]
            e = int(sci[k + 1:])
            if e < -4 or e >= p:
                frac = _drop_zeros(d[1:])
                s = d[0] + ("." + frac if frac != "" else "")
                ae = abs(e)
                s += "e" + ("+" if e >= 0 else "-") + "0" * (3 - len(str(ae))) + str(ae)
            elif e >= 0:
                whole = d[: e + 1]
                if len(whole) < e + 1:
                    whole += "0" * (e + 1 - len(whole))
                frac = _drop_zeros(d[e + 1:])
                s = whole + ("." + frac if frac != "" else "")
            else:
                frac = _drop_zeros("0" * (-e - 1) + d)
                s = "0." + frac if frac != "" else "0"
        if math.copysign(1.0, x) < 0.0:
            s = "-" + s
        elif sign == "+":
            s = "+" + s
        elif sign == " ":
            s = " " + s
    return s.upper() if upper else s


def _hexstring_of_float(x: float, prec: int, sign_style: str) -> str:
    """caml_hexstring_of_float: "0x1.8p+0", the exponent decimal. A positive value takes the sign [sign_style]
    ('+', ' ' or none). A precision below 13 rounds the mantissa, ties to even; a negative precision writes as
    many digits as the value needs."""
    bits = struct.unpack("<q", struct.pack("<d", x))[0]
    sign = bits < 0
    exp = (bits >> 52) & 0x7FF
    m = bits & ((1 << 52) - 1)
    out = "-" if sign else ("+" if sign_style == "+" else " " if sign_style == " " else "")
    if exp == 0x7FF:
        return out + ("infinity" if m == 0 else "nan")
    out += "0x"
    if exp == 0:
        e = -1022 if m != 0 else 0
    else:
        e = exp - 1023
        m = m | (1 << 52)
    if 0 <= prec < 13:
        unit = 1 << (52 - prec * 4)
        half = unit >> 1
        frac = m & (unit - 1)
        m = m & ~(unit - 1)
        if frac > half or (frac == half and (m & unit) != 0):
            m += unit
    out += "0123456789abcdef"[m >> 52]
    m = (m << 4) & ((1 << 56) - 1)
    if prec > 0 or (prec < 0 and m != 0):
        out += "."
        while prec > 0 or (prec < 0 and m != 0):
            out += "0123456789abcdef"[m >> 52]
            m = (m << 4) & ((1 << 56) - 1)
            prec -= 1
    return out + "p" + ("+" if e >= 0 else "-") + str(abs(e))


def _float_conv(flags: str, conv: str, x: float) -> str:
    """A float by C's printf rules: the flags, width and precision are all in [flags] (as the translator writes a
    format out). The width is applied after the exponent has its host's digits, as OCaml's fix_padding does.
    [conv] is one of f e E g G h H F (and #F, OCaml's hexadecimal float with "infinity" for infinities)."""
    i = 0
    while i < len(flags) and flags[i] in "-+ #0":
        i += 1
    f = flags[:i]
    j = i
    while j < len(flags) and "0" <= flags[j] <= "9":
        j += 1
    width = int(flags[i:j]) if j > i else 0
    prec = -1
    if j < len(flags) and flags[j] == ".":
        j += 1
        k = j
        while k < len(flags) and "0" <= flags[k] <= "9":
            k += 1
        prec = int(flags[j:k]) if k > j else 0
    if conv == "h" or conv == "H" or (conv == "F" and "#" in f):
        # caml_hexstring_of_float; %H uppercases it, %#F keeps "infinity" and "nan" for the special values
        sign_style = "+" if "+" in f else " " if " " in f else ""
        s = _hexstring_of_float(x, prec, sign_style)
        if conv == "F":
            if math.isnan(x):
                s = "nan"
            elif math.isinf(x):
                s = "neg_infinity" if x < 0.0 else "infinity"
        elif conv == "H":
            s = s.upper()
        return _fix_pad(f, width, s)
    if conv == "F":
        # OCaml's %F: the "OCaml float format", %.12g (or the precision given), a trailing point where the text
        # would otherwise read back as an integer, and infinity / neg_infinity / nan for the special values
        p = 12 if prec < 0 else prec
        if math.isnan(x):
            s = "nan"
        elif math.isinf(x):
            s = "neg_infinity" if x < 0.0 else "infinity"
        else:
            sign_flags = "+" if "+" in f else " " if " " in f else ""
            s = _host_g(x, p, sign_flags, False)
            if "." not in s and "e" not in s and "E" not in s:
                s += "."
        return _fix_pad(f, width, s)
    spec = ""
    if "+" in f:
        spec += "+"
    elif " " in f:
        spec += " "
    if prec >= 0:
        spec += "." + str(prec)
    spec += conv
    if math.isnan(x) or math.isinf(x):
        # ("inf" and "nan" are lower case whatever the conversion, and + and space add no sign, as the C library
        # of this host writes them; zero padding still goes after a minus)
        if math.isnan(x):
            s = "nan"
        elif x < 0.0:
            s = "-inf"
        else:
            s = "inf"
    else:
        sign_flags = "+" if "+" in f else " " if " " in f else ""
        if conv == "g" or conv == "G":
            s = _host_g(x, prec, sign_flags, conv == "G")
        else:
            s = format(x, spec)
            if conv == "e" or conv == "E":
                s = _host_exponent(s)
    return _fix_pad(f, width, s)


def format_g(flags: str, x: float) -> bytes:
    return _float_conv(flags, "g", x).encode()


def format_f(flags: str, x: float) -> bytes:
    return _float_conv(flags, "f", x).encode()


def format_e(flags: str, x: float) -> bytes:
    return _float_conv(flags, "e", x).encode()


def format_s(flags: str, s: bytes) -> bytes:
    n = int(flags.replace("-", ""))
    pad = b" " * (n - len(s))
    return s + pad if "-" in flags else pad + s


def prerr_endline(s: bytes) -> None:
    print(s.decode("utf-8", "surrogateescape"), file=sys.stderr)


def print_endline(s: bytes) -> None:
    print(s.decode("utf-8", "surrogateescape"))


def print_bytes(s: bytes) -> None:
    """Stdlib.print_bytes, and print_string: the bytes, no newline after them"""
    print(s.decode("utf-8", "surrogateescape"), end="")


def print_string(s: bytes) -> None:
    print_bytes(s)


def read_file(path: bytes) -> bytes:
    try:
        with open(path.decode("utf-8", "surrogateescape"), "rb") as f:
            return f.read()
    except OSError as e:
        raise _sys_error(path, e) from e


def string_fold_left[A](a: A, s: bytes, f: Callable[[A, int], A]) -> A:
    for c in s:
        a = f(a, c)
    return a


def ldexp(x: float, n: int) -> float:
    return float_ldexp(x, n)


def power(x: float, y: float) -> float:
    return float_pow(x, y)


def int64_to_int32(n: int) -> int:
    n &= 0xFFFFFFFF
    return n - 0x100000000 if n >> 31 else n


def format_h(flags: str, x: float) -> bytes:
    """C's %h: a hexadecimal float, as many digits as the value needs unless a precision says otherwise"""
    return _float_conv(flags, "h", x).encode()


def format_H(flags: str, x: float) -> bytes:
    """OCaml's %H: %h in upper case, INFINITY and NAN too"""
    return _float_conv(flags, "H", x).encode()


def format_F(flags: str, x: float) -> bytes:
    """OCaml's %F: the OCaml float format (%.12g, then a point unless the text has one or an exponent);
    infinity, neg_infinity and nan for the special values. A '#' flag makes it %#F, a hexadecimal float."""
    return _float_conv(flags, "F", x).encode()


def char_quoted(c: int) -> bytes:
    if c == 39:
        return b"'\\''"
    return b"'" + (b'"' if c == 34 else string_escaped(bytes([c]))) + b"'"


def float_sign_bit(x: float) -> bool:
    return math.copysign(1.0, x) < 0.0


def float_is_nan(x: float) -> bool:
    return x != x


def float_is_integer(x: float) -> bool:
    return float_floor(x) == x and not math.isinf(x)


def uchar_utf_decode_is_valid(d: UtfDecode) -> bool:
    return d.valid


def uchar_utf_decode_uchar(d: UtfDecode) -> int:
    return d.uchar


def array_mapi[A, B](a: list[A], f: Callable[[int, A], B]) -> list[B]:
    return [f(i, a[i]) for i in range(len(a))]


def int64_of_float(x: float) -> int:
    """(OCaml's answer past 64 bits is the processor's)"""
    return int(x) if -9223372036854775808.0 <= x < 9223372036854775808.0 else -0x8000000000000000


def float_of_string(s: bytes) -> float:
    return float(s.decode())


def float_of_string_opt(s: bytes) -> Some[float] | None:
    try:
        return Some(float(s.decode()))
    except ValueError:
        return None


# -- Hashtbl.hash: OCaml's MurmurHash3 -----------------------------------------


# (Each step of a hash is a variable of its own, cut to 32 bits: so the compiler keeps every one in a machine integer, and
# works out no more of a product.)
def _hash_mix(h: int, d: int) -> int:
    b = (d & 0xFFFFFFFF) * 0xCC9E2D51 & 0xFFFFFFFF
    c = (b << 15 | b >> 17) & 0xFFFFFFFF
    e = c * 0x1B873593 & 0xFFFFFFFF
    f = (h ^ e) & 0xFFFFFFFF
    g = (f << 13 | f >> 19) & 0xFFFFFFFF
    return g * 5 + 0xE6546B64 & 0xFFFFFFFF


def _hash_final(h: int) -> int:
    a = h & 0xFFFFFFFF
    b = (a ^ a >> 16) & 0xFFFFFFFF
    c = b * 0x85EBCA6B & 0xFFFFFFFF
    d = (c ^ c >> 13) & 0xFFFFFFFF
    e = d * 0xC2B2AE35 & 0xFFFFFFFF
    return (e ^ e >> 16) & 0x3FFFFFFF


def hash_int(n: int) -> int:
    n = 2 * n + 1
    return _hash_final(_hash_mix(0, (n >> 32 ^ n >> 63 ^ n) & 0xFFFFFFFF))


def _hash_words(h: int, s: bytes) -> int:
    """_hash_mix of each 32 bits of a string and of what is left, then its length: most of the tables' keys are strings"""
    n = len(s)
    a = h & 0xFFFFFFFF
    for k in range(n // 4):
        w = struct.unpack_from("<I", s, 4 * k)[0] & 0xFFFFFFFF
        b = w * 0xCC9E2D51 & 0xFFFFFFFF
        c = (b << 15 | b >> 17) & 0xFFFFFFFF
        e = c * 0x1B873593 & 0xFFFFFFFF
        f = (a ^ e) & 0xFFFFFFFF
        g = (f << 13 | f >> 19) & 0xFFFFFFFF
        a = g * 5 + 0xE6546B64 & 0xFFFFFFFF
    i = n - n % 4
    if i < n:
        x = s[i]
        y = s[i + 1] if i + 1 < n else 0
        z = s[i + 2] if i + 2 < n else 0
        a = _hash_mix(a, x | y << 8 | z << 16)
    return (a ^ n & 0xFFFFFFFF) & 0xFFFFFFFF


def hash_bytes(s: bytes) -> int:
    return _hash_final(_hash_words(0, s))


def _hash_mix_intnat(h: int, d: int) -> int:
    """caml_hash_mix_intnat: the immediate ([d] is the tagged value, as the runtime gives it)"""
    n = (d >> 32) ^ (d >> 63) ^ d
    return _hash_mix(h, n & 0xFFFFFFFF)


def _hash_mix_string(h: int, s: bytes) -> int:
    """caml_hash_mix_string: 32-bit little-endian blocks, then the rest, then the length"""
    return _hash_words(h, s)


def _hash_mix_double(h: int, x: float) -> int:
    """caml_hash_mix_double: the two 32-bit halves, low first; every NaN and -0.0 made one"""
    bits = struct.unpack("<q", struct.pack("<d", x))[0]
    lo = bits & 0xFFFFFFFF
    hi = bits >> 32 & 0xFFFFFFFF
    if (hi & 0x7FF00000) == 0x7FF00000 and (lo | (hi & 0xFFFFF)) != 0:
        hi = 0x7FF00000
        lo = 1
    elif hi == 0x80000000 and lo == 0:
        hi = 0
    return _hash_mix(_hash_mix(h, lo), hi)


def hash_mix_intnat(h: int, n: int) -> int:
    return _hash_mix_intnat(h, n)


def hash_mix_int(h: int, n: int) -> int:
    """an immediate: 2 n + 1"""
    return _hash_mix_intnat(h, 2 * int_wrap(n) + 1)


def hash_mix_string(h: int, s: bytes) -> int:
    return _hash_mix_string(h, bytes(s))


def hash_mix_double(h: int, x: float) -> int:
    return _hash_mix_double(h, x)


def hash_final(h: int) -> int:
    return _hash_final(h)


def hash_float(x: float) -> int:
    return _hash_final(_hash_mix_double(0, x))


def ocaml_hash(x: int | float | bytes | bytearray | None) -> int:
    """Hashtbl.hash of a value that is a number, a string, or nothing. A value of a type of the program is hashed
    by a function the translator writes for it (hash_mix_int and the others below), since this runtime cannot look
    into a class it is not told of."""
    if x is None:
        return _hash_final(_hash_mix_intnat(0, 1))
    if isinstance(x, int):
        return _hash_final(_hash_mix_intnat(0, 2 * int_wrap(x) + 1))
    if isinstance(x, float):
        return hash_float(x)
    if isinstance(x, bytes):
        return _hash_final(_hash_mix_string(0, x))
    if isinstance(x, bytearray):
        return _hash_final(_hash_mix_string(0, bytes(x)))
    return 0


# The arithmetic of floats in OCaml is C's: an infinity or a nan where Python's raises OverflowError, ValueError or ZeroDivisionError.
def float_div(x: float, y: float) -> float:
    if y != 0.0:
        return x / y
    if x == 0.0 or math.isnan(x):
        return float("nan")
    return float("inf") if math.copysign(1.0, x) == math.copysign(1.0, y) else float("-inf")


def float_rem(x: float, y: float) -> float:
    if y == 0.0 or math.isinf(x):
        return float("nan")
    return math.fmod(x, y)


def float_copy_sign(x: float, y: float) -> float:
    return math.copysign(x, y)


def float_floor(x: float) -> float:
    return math.copysign(float(math.floor(x)), x) if abs(x) < 4503599627370496.0 else x


def float_pow(x: float, y: float) -> float:
    try:
        return math.pow(x, y)
    except OverflowError:
        pass
    except ValueError:
        if x != 0.0:
            return float("nan")
    # (too large, or 0.0 to a negative power; its sign is x's where y is an odd integer)
    return float("-inf") if math.copysign(1.0, x) < 0.0 and math.fabs(math.fmod(y, 2.0)) == 1.0 else float("inf")


def int64_pred(n: int) -> int:
    return int64_wrap(n - 1)


def int64_succ(n: int) -> int:
    return int64_wrap(n + 1)


def list_to_seq[A](l: Cons[A] | None) -> Cons[A] | None:
    return l


def string_of_seq(l: Cons[int] | None) -> bytes:
    b = bytearray()
    while l is not None:
        b.append(l.head)
        l = l.tail
    return bytes(b)


def list_of_seq[A](l: Cons[A] | None) -> Cons[A] | None:
    return l


def string_to_seq(s: bytes) -> Cons[int] | None:
    r: Cons[int] | None = None
    i = len(s) - 1
    while i >= 0:
        r = Cons(s[i], r)
        i -= 1
    return r


# -- results, File names, Sys, and the rest of List, Array, Bool, Char, Float, bits, Digest, Queue, Stack ----


@dataclass(slots=True, frozen=True)
class Ok[T]:
    """OCaml's result: the value of a success"""

    v: T


@dataclass(slots=True, frozen=True)
class Error[E]:
    """OCaml's result: the value of a failure"""

    e: E


class Empty(Exception):
    """OCaml's Queue.Empty and Stack.Empty"""


@dataclass(slots=True)
class Queue[T]:
    """OCaml's mutable first in first out queue: the front is items[0]"""

    items: list[T]


@dataclass(slots=True)
class Stack[T]:
    """OCaml's mutable stack: the top is items[-1]"""

    items: list[T]


_FILENAME_WINDOWS = os.name == "nt"


def _filename_is_dir_sep(c: int) -> bool:
    """Windows separates on '/', '\\' and ':'; the other systems on '/' only"""
    if _FILENAME_WINDOWS:
        return c == 47 or c == 92 or c == 58
    return c == 47


def _filename_dir_sep() -> bytes:
    return b"\\" if _FILENAME_WINDOWS else b"/"


def _filename_has_drive(s: bytes) -> bool:
    return len(s) >= 2 and (65 <= s[0] <= 90 or 97 <= s[0] <= 122) and s[1] == 58


def _filename_drive_and_path(s: bytes) -> tuple[bytes, bytes]:
    if _FILENAME_WINDOWS and _filename_has_drive(s):
        return (s[:2], s[2:])
    return (b"", s)


def _filename_generic_basename(name: bytes) -> bytes:
    """OCaml's Filename.basename, with that system's separators"""
    n = len(name)
    if n == 0:
        return b"."
    i = n - 1
    while i >= 0 and _filename_is_dir_sep(name[i]):
        i -= 1
    if i < 0:
        return name[:1]
    end = i + 1
    while i >= 0 and not _filename_is_dir_sep(name[i]):
        i -= 1
    return name[i + 1 : end]


def _filename_generic_dirname(name: bytes) -> bytes:
    """OCaml's Filename.dirname, with that system's separators"""
    n = len(name)
    if n == 0:
        return b"."
    i = n - 1
    while i >= 0 and _filename_is_dir_sep(name[i]):
        i -= 1
    if i < 0:
        return name[:1]
    while i >= 0 and not _filename_is_dir_sep(name[i]):
        i -= 1
    if i < 0:
        return b"."
    while i >= 0 and _filename_is_dir_sep(name[i]):
        i -= 1
    if i < 0:
        return name[:1]
    return name[: i + 1]


def _filename_extension_len(name: bytes) -> int:
    """The last extension's length: with runs of dots it starts at the rightmost dot, as OCaml does"""
    n = len(name)
    i = n - 1
    while i >= 0 and not _filename_is_dir_sep(name[i]):
        if name[i] == 46:
            j = i - 1
            while j >= 0 and name[j] == 46:
                j -= 1
            if j < 0 or _filename_is_dir_sep(name[j]):
                return 0
            return n - i
        i -= 1
    return 0


def filename_concat(dir: bytes, name: bytes) -> bytes:
    l = len(dir)
    if l == 0 or _filename_is_dir_sep(dir[l - 1]):
        return dir + name
    return dir + _filename_dir_sep() + name


def filename_basename(path: bytes) -> bytes:
    return _filename_generic_basename(_filename_drive_and_path(path)[1])


def filename_dirname(path: bytes) -> bytes:
    drive, body = _filename_drive_and_path(path)
    return drive + _filename_generic_dirname(body)


def filename_is_relative(path: bytes) -> bool:
    if _FILENAME_WINDOWS:
        if len(path) >= 1 and (path[0] == 47 or path[0] == 92):
            return False
        return len(path) < 2 or path[1] != 58
    return len(path) < 1 or path[0] != 47


def filename_remove_extension(path: bytes) -> bytes:
    l = _filename_extension_len(path)
    return path if l == 0 else path[: len(path) - l]


def sys_file_exists(path: bytes) -> bool:
    return os.path.exists(path.decode("utf-8", "surrogateescape"))


def sys_getcwd() -> bytes:
    return os.getcwd().encode("utf-8", "surrogateescape")


def sys_getenv_opt(name: bytes) -> Some[bytes] | None:
    v = os.environ.get(name.decode("utf-8", "surrogateescape"))
    return Some(v.encode("utf-8", "surrogateescape")) if v is not None else None


def sys_time() -> float:
    """OCaml's Sys.time is processor time; the closest here is a monotonic clock"""
    return time.perf_counter()


def list_compare_lengths[A, B](a: Cons[A] | None, b: Cons[B] | None) -> int:
    while a is not None and b is not None:
        a = a.tail
        b = b.tail
    return 1 if a is not None else -1 if b is not None else 0


def list_compare_length_with[A](a: Cons[A] | None, n: int) -> int:
    while a is not None:
        if n <= 0:
            return 1
        a = a.tail
        n -= 1
    return 0 if n == 0 else -1 if n > 0 else 1


def list_exists2[A, B](a: Cons[A] | None, b: Cons[B] | None, f: Callable[[A, B], bool]) -> bool:
    while a is not None and b is not None:
        if f(a.head, b.head):
            return True
        a = a.tail
        b = b.tail
    if a is not None or b is not None:
        raise InvalidArgument(b"List.exists2")
    return False


def list_fold_right2[A, B, C](a: Cons[A] | None, b: Cons[B] | None, c: C, f: Callable[[A, B, C], C]) -> C:
    pairs: list[tuple[A, B]] = []
    while a is not None and b is not None:
        pairs.append((a.head, b.head))
        a = a.tail
        b = b.tail
    if a is not None or b is not None:
        raise InvalidArgument(b"List.fold_right2")
    r: C = c
    for x, y in reversed(pairs):
        r = f(x, y, r)
    return r


def list_partition_map[A, B, C](l: Cons[A] | None, f: Callable[[A], Left[B] | Right[C]]) -> tuple[Cons[B] | None, Cons[C] | None]:
    yes: Cons[B] | None = None
    no: Cons[C] | None = None
    while l is not None:
        r = f(l.head)
        if isinstance(r, Left):
            yes = Cons(r.v, yes)
        else:
            no = Cons(r.e, no)
        l = l.tail
    return (list_rev(yes), list_rev(no))


def list_remove_assoc[A, B](l: Cons[tuple[A, B]] | None, is_key: Callable[[A], bool]) -> Cons[tuple[A, B]] | None:
    r: Cons[tuple[A, B]] | None = None
    while l is not None:
        if is_key(l.head[0]):
            return list_rev_append(list_rev(r), l.tail)
        r = Cons(l.head, r)
        l = l.tail
    return list_rev(r)


def option_join[A](o: Some[Some[A] | None] | None) -> Some[A] | None:
    return o.v if o is not None else None


def array_mem[A](x: A, a: list[A], eq: Callable[[A, A], bool]) -> bool:
    for e in a:
        if eq(e, x):
            return True
    return False


def array_exists[A](a: list[A], f: Callable[[A], bool]) -> bool:
    for x in a:
        if f(x):
            return True
    return False


def array_map2[A, B, C](a: list[A], b: list[B], f: Callable[[A, B], C]) -> list[C]:
    if len(a) != len(b):
        raise InvalidArgument(b"Array.map2: arrays must have the same length")
    out: list[C] = []
    for i in range(len(a)):
        out.append(f(a[i], b[i]))
    return out


def array_for_all[A](a: list[A], f: Callable[[A], bool]) -> bool:
    for x in a:
        if not f(x):
            return False
    return True


def array_fill[A](a: list[A], start: int, n: int, x: A) -> None:
    for i in range(start, start + n):
        a[i] = x


def bool_to_int(b: bool) -> int:
    return 1 if b else 0


def char_lowercase_ascii(c: int) -> int:
    return c + 32 if 65 <= c <= 90 else c


def char_uppercase_ascii(c: int) -> int:
    return c - 32 if 97 <= c <= 122 else c


def float_is_finite(x: float) -> bool:
    return math.isfinite(x)


def float_ldexp(x: float, n: int) -> float:
    try:
        return math.ldexp(x, n)
    except OverflowError:
        return math.copysign(float("inf"), x)


def int32_float_of_bits(n: int) -> float:
    return struct.unpack("<f", struct.pack("<I", n & 0xFFFFFFFF))[0]


def int64_bits_of_float(x: float) -> int:
    return struct.unpack("<q", struct.pack("<d", x))[0]


_HEX_DIGITS = b"0123456789abcdef"


def digest_string(s: bytes) -> bytes:
    return hashlib.md5(s).digest()


def digest_to_hex(d: bytes) -> bytes:
    out = bytearray()
    for b in d:
        out.append(_HEX_DIGITS[b >> 4])
        out.append(_HEX_DIGITS[b & 15])
    return bytes(out)


def queue_create() -> Queue[Any]:
    """A queue of any element: Queue.create takes no argument to infer one from"""
    return Queue[Any]([])


def queue_add[T](x: T, q: Queue[T]) -> None:
    q.items.append(x)


def queue_push[T](x: T, q: Queue[T]) -> None:
    """OCaml's Queue.push is a synonym for add: the new element goes at the back"""
    q.items.append(x)


def queue_take[T](q: Queue[T]) -> T:
    if not q.items:
        raise Empty()
    return q.items.pop(0)


def queue_take_opt[T](q: Queue[T]) -> Some[T] | None:
    if not q.items:
        return None
    return Some(q.items.pop(0))


def queue_pop[T](q: Queue[T]) -> T:
    """OCaml's Queue.pop is a synonym for take: it gives the element back"""
    return queue_take(q)


def queue_drop[T](q: Queue[T]) -> None:
    """OCaml's Queue.drop: take and discard"""
    if not q.items:
        raise Empty()
    q.items.pop(0)


def queue_peek[T](q: Queue[T]) -> T:
    if not q.items:
        raise Empty()
    return q.items[0]


def queue_peek_opt[T](q: Queue[T]) -> Some[T] | None:
    if not q.items:
        return None
    return Some(q.items[0])


def queue_top[T](q: Queue[T]) -> T:
    return queue_peek(q)


def queue_top_opt[T](q: Queue[T]) -> Some[T] | None:
    return queue_peek_opt(q)


def queue_clear[T](q: Queue[T]) -> None:
    q.items.clear()


def queue_copy[T](q: Queue[T]) -> Queue[T]:
    return Queue[T](q.items.copy())


def queue_is_empty[T](q: Queue[T]) -> bool:
    return len(q.items) == 0


def queue_length[T](q: Queue[T]) -> int:
    return len(q.items)


def queue_iter[T](q: Queue[T], f: Callable[[T], None]) -> None:
    for x in q.items:
        f(x)


def queue_fold[T, A](a: A, q: Queue[T], f: Callable[[A, T], A]) -> A:
    """OCaml's Queue.fold: the function gets the accumulator first, from the front to the back"""
    for x in q.items:
        a = f(a, x)
    return a


def queue_transfer[T](a: Queue[T], b: Queue[T]) -> None:
    b.items.extend(a.items)
    a.items.clear()


def stack_create() -> Stack[Any]:
    """A stack of any element: Stack.create takes no argument to infer one from"""
    return Stack[Any]([])


def stack_push[T](x: T, s: Stack[T]) -> None:
    s.items.append(x)


def stack_pop[T](s: Stack[T]) -> T:
    if not s.items:
        raise Empty()
    return s.items.pop()


def stack_pop_opt[T](s: Stack[T]) -> Some[T] | None:
    if not s.items:
        return None
    return Some(s.items.pop())


def stack_top[T](s: Stack[T]) -> T:
    if not s.items:
        raise Empty()
    return s.items[-1]


def stack_top_opt[T](s: Stack[T]) -> Some[T] | None:
    if not s.items:
        return None
    return Some(s.items[-1])


def stack_peek[T](s: Stack[T]) -> T:
    return stack_top(s)


def stack_peek_opt[T](s: Stack[T]) -> Some[T] | None:
    return stack_top_opt(s)


def stack_clear[T](s: Stack[T]) -> None:
    s.items.clear()


def stack_copy[T](s: Stack[T]) -> Stack[T]:
    return Stack[T](s.items.copy())


def stack_is_empty[T](s: Stack[T]) -> bool:
    return len(s.items) == 0


def stack_length[T](s: Stack[T]) -> int:
    return len(s.items)


def stack_iter[T](s: Stack[T], f: Callable[[T], None]) -> None:
    for x in reversed(s.items):
        f(x)


def stack_fold[T, A](a: A, s: Stack[T], f: Callable[[A, T], A]) -> A:
    """OCaml's Stack.fold: the function gets the accumulator first, from the top to the bottom"""
    for x in reversed(s.items):
        a = f(a, x)
    return a


# -- what else the compiler uses of the library --------------------------------


@dataclass(slots=True, frozen=True)
class Left[T]:
    v: T


@dataclass(slots=True, frozen=True)
class Right[E]:
    e: E


def filename_check_suffix(name: bytes, suffix: bytes) -> bool:
    if sys_win32():
        return name.lower().endswith(suffix.lower())
    return name.endswith(suffix)


def int32_bits_of_float(x: float) -> int:
    return struct.unpack("<i", struct.pack("<f", x))[0]


def list_fold_left2[A, B, C](a: C, l: Cons[A] | None, m: Cons[B] | None, f: Callable[[C, A, B], C]) -> C:
    while l is not None and m is not None:
        a = f(a, l.head, m.head)
        l = l.tail
        m = m.tail
    if l is not None or m is not None:
        raise InvalidArgument(b"List.fold_left2")
    return a


def result_is_ok[T, E](r: Ok[T] | Error[E]) -> bool:
    return isinstance(r, Ok)


def result_is_error[T, E](r: Ok[T] | Error[E]) -> bool:
    return isinstance(r, Error)


def result_map[A, B, E](r: Ok[A] | Error[E], f: Callable[[A], B]) -> Ok[B] | Error[E]:
    if isinstance(r, Ok):
        return Ok(f(r.v))
    return r


def result_map_error[A, E, F](r: Ok[A] | Error[E], f: Callable[[E], F]) -> Ok[A] | Error[F]:
    if isinstance(r, Error):
        return Error(f(r.e))
    return r


def result_bind[A, B, E](r: Ok[A] | Error[E], f: Callable[[A], Ok[B] | Error[E]]) -> Ok[B] | Error[E]:
    if isinstance(r, Ok):
        return f(r.v)
    return r


def result_to_option[A, E](r: Ok[A] | Error[E]) -> Some[A] | None:
    if isinstance(r, Ok):
        return Some(r.v)
    return None


def result_get_ok[A, E](r: Ok[A] | Error[E]) -> A:
    if isinstance(r, Ok):
        return r.v
    raise InvalidArgument(b"Result.get_ok")


def result_get_error[A, E](r: Ok[A] | Error[E]) -> E:
    if isinstance(r, Error):
        return r.e
    raise InvalidArgument(b"Result.get_error")


def sys_is_directory(path: bytes) -> bool:
    name = path.decode("utf-8", "surrogateescape")
    if os.path.isdir(name):
        return True
    try:
        os.stat(name)   # (OCaml's fails where nothing is there)
    except OSError as e:
        raise _sys_error(path, e) from e
    return False


def filename_dir_sep() -> bytes:
    return b"\\" if os.name == "nt" else b"/"


def printexc_to_string(e: Exception) -> bytes:
    """The exception's name (OCaml writes its arguments too)"""
    return type(e).__name__.encode()


def sys_argv() -> list[bytes]:
    return [a.encode("utf-8", "surrogateescape") for a in sys.argv]


def sys_executable_name() -> bytes:
    return os.path.realpath(sys.argv[0]).encode("utf-8", "surrogateescape")


def unix_gettimeofday() -> float:
    return time.time()


def write_file(path: bytes, data: bytes) -> None:
    try:
        with open(path.decode("utf-8", "surrogateescape"), "wb") as f:
            f.write(data)
    except OSError as e:
        raise _sys_error(path, e) from e


def eprintf_bytes(s: bytes) -> None:
    print(s.decode("utf-8", "surrogateescape"), end="", file=sys.stderr)


def sys_readdir(path: bytes) -> list[bytes]:
    try:
        names = os.listdir(path.decode("utf-8", "surrogateescape"))
    except OSError as e:
        raise _sys_error(path, e) from e
    return [name.encode("utf-8", "surrogateescape") for name in names]


def filename_chop_suffix(name: bytes, suffix: bytes) -> bytes:
    if not filename_check_suffix(name, suffix):
        raise InvalidArgument(b"Filename.chop_suffix")
    return name[:len(name) - len(suffix)]


# -- channels: the whole Stdlib API over the bytes of a file held in memory ----


@dataclass(slots=True)
class In_channel:
    data: bytes
    pos: int


@dataclass(slots=True)
class Out_channel:
    path: bytes
    data: bytearray
    pos: int


def open_in_bin(path: bytes) -> In_channel:
    return In_channel(read_file(path), 0)


def in_channel_length(ic: In_channel) -> int:
    return len(ic.data)


def really_input_string(ic: In_channel, n: int) -> bytes:
    if n < 0:
        raise InvalidArgument(b"really_input_string")
    if ic.pos + n > len(ic.data):
        raise EOFError()
    s = ic.data[ic.pos : ic.pos + n]
    ic.pos += n
    return s


def really_input(ic: In_channel, buf: bytearray, ofs: int, n: int) -> None:
    if n < 0 or ofs < 0 or ofs + n > len(buf):
        raise InvalidArgument(b"really_input")
    if ic.pos + n > len(ic.data):
        raise EOFError()
    buf[ofs : ofs + n] = ic.data[ic.pos : ic.pos + n]
    ic.pos += n


def input_char(ic: In_channel) -> int:
    if ic.pos >= len(ic.data):
        raise EOFError()
    c = ic.data[ic.pos]
    ic.pos += 1
    return c


def input_byte(ic: In_channel) -> int:
    return input_char(ic)


def input(ic: In_channel, buf: bytearray, ofs: int, length: int) -> int:
    """Stdlib.input: at most [length] bytes into [buf] at [ofs], giving how many; 0 at the end"""
    if ofs < 0 or length < 0 or ofs + length > len(buf):
        raise InvalidArgument(b"input")
    n = len(ic.data) - ic.pos
    if n > length:
        n = length
    if n > 0:
        buf[ofs : ofs + n] = ic.data[ic.pos : ic.pos + n]
        ic.pos += n
    return n


def input_line(ic: In_channel) -> bytes:
    if ic.pos >= len(ic.data):
        raise EOFError()
    end = ic.data.find(b"\n", ic.pos)
    if end < 0:
        s = ic.data[ic.pos:]
        ic.pos = len(ic.data)
        return s
    s = ic.data[ic.pos:end]
    ic.pos = end + 1
    return s


def seek_in(ic: In_channel, n: int) -> None:
    if n < 0 or n > len(ic.data):
        raise SysError(b"seek_in")
    ic.pos = n


def pos_in(ic: In_channel) -> int:
    return ic.pos


def close_in(ic: In_channel) -> None:
    pass


def open_out_bin(path: bytes) -> Out_channel:
    return Out_channel(path, bytearray(), 0)


def _out_write(oc: Out_channel, s: bytes) -> None:
    if oc.pos > len(oc.data):
        oc.data.extend(b"\x00" * (oc.pos - len(oc.data)))
    end = oc.pos + len(s)
    if oc.pos == len(oc.data):
        oc.data.extend(s)
    else:
        oc.data[oc.pos:end] = s
    oc.pos = end


def output_char(oc: Out_channel, c: int) -> None:
    _out_write(oc, bytes([c & 0xFF]))


def output_byte(oc: Out_channel, b: int) -> None:
    _out_write(oc, bytes([b & 0xFF]))


def output_string(oc: Out_channel, s: bytes) -> None:
    _out_write(oc, s)


def output_bytes(oc: Out_channel, b: bytes) -> None:
    _out_write(oc, b)


def output(oc: Out_channel, buf: bytearray, ofs: int, n: int) -> None:
    if ofs < 0 or n < 0 or ofs + n > len(buf):
        raise InvalidArgument(b"output")
    _out_write(oc, bytes(buf[ofs : ofs + n]))


def seek_out(oc: Out_channel, n: int) -> None:
    if n < 0:
        raise SysError(b"seek_out")
    oc.pos = n


def pos_out(oc: Out_channel) -> int:
    return oc.pos


def out_channel_length(oc: Out_channel) -> int:
    return len(oc.data)


def buffer_nth(b: bytearray, i: int) -> int:
    if i < 0 or i >= len(b):
        raise InvalidArgument(b"Buffer.nth")
    return b[i]


def buffer_add_buffer(b: bytearray, other: bytearray) -> None:
    b.extend(bytes(other))


def buffer_add_uint8(b: bytearray, n: int) -> None:
    b.append(n & 255)


def buffer_add_int32_be(b: bytearray, n: int) -> None:
    for k in (24, 16, 8, 0):
        b.append(n >> k & 255)


def buffer_add_uint16_le(b: bytearray, n: int) -> None:
    b.append(n & 255)
    b.append(n >> 8 & 255)


def buffer_add_int32_le(b: bytearray, n: int) -> None:
    for k in (0, 8, 16, 24):
        b.append(n >> k & 255)


def buffer_add_int64_le(b: bytearray, n: int) -> None:
    for k in (0, 8, 16, 24, 32, 40, 48, 56):
        b.append(n >> k & 255)


def buffer_to_bytes(b: bytearray) -> bytearray:
    return bytearray(bytes(b))


def bytes_equal(a: bytearray, b: bytearray) -> bool:
    return a == b


def buffer_add_bytes(b: bytearray, other: bytearray) -> None:
    b.extend(bytes(other))


def bytes_set_uint16_le(b: bytearray, i: int, n: int) -> None:
    b[i] = n & 255
    b[i + 1] = n >> 8 & 255


def int32_of_int(n: int) -> int:
    n = n & 0xFFFFFFFF
    return n - 0x100000000 if n >= 0x80000000 else n


def int32_to_int(n: int) -> int:
    return n


def buffer_truncate(b: bytearray, n: int) -> None:
    if n < 0 or n > len(b):
        raise InvalidArgument(b"Buffer.truncate")
    while len(b) > n:
        b.pop()


def buffer_add_substring(b: bytearray, s: bytes, i: int, n: int) -> None:
    if i < 0 or n < 0 or i > len(s) - n:
        raise InvalidArgument(b"Buffer.add_substring")
    b.extend(s[i:i + n])


def string_contains_from(s: bytes, i: int, c: int) -> bool:
    if i < 0 or i > len(s):
        raise InvalidArgument(b"String.contains_from / Bytes.contains_from")
    return c in s[i:]


def buffer_output_buffer(oc: Out_channel, b: bytearray) -> None:
    _out_write(oc, bytes(b))


def flush(oc: Out_channel) -> None:
    pass


def close_out(oc: Out_channel) -> None:
    write_file(oc.path, bytes(oc.data))


def bytes_create(n: int) -> bytearray:
    return bytearray(n)


def bytes_make(n: int, c: int) -> bytearray:
    b = bytearray(n)
    if c != 0:
        bytes_fill(b, 0, n, c)
    return b


def bytes_fill(b: bytearray, start: int, n: int, c: int) -> None:
    if start < 0 or n < 0 or start + n > len(b):
        raise InvalidArgument(b"String.fill / Bytes.fill")
    for i in range(start, start + n):
        b[i] = c


def bytes_of_string(s: bytes) -> bytearray:
    return bytearray(s)


def bytes_sub_string(b: bytearray, ofs: int, n: int) -> bytes:
    if ofs < 0 or n < 0 or ofs + n > len(b):
        raise InvalidArgument(b"Bytes.sub_string")
    return bytes(b[ofs : ofs + n])


# -- lexing: the lexbuf of a generated lexer ------------------------------------


@dataclass(slots=True)
class Position:
    pos_fname: bytes
    pos_lnum: int
    pos_bol: int
    pos_cnum: int


@dataclass(slots=True)
class Lexbuf:
    refill_buff: Callable[[Lexbuf], None]
    lex_buffer: bytes
    lex_buffer_len: int
    lex_curr_pos: int
    lex_start_p: Position
    lex_curr_p: Position
    lex_abs_pos: int
    lex_mem: list[int]
    lex_start_pos: int


def _lexbuf_no_refill(lb: Lexbuf) -> None:
    pass


def _lexbuf_zero_pos() -> Position:
    return Position(b"", 1, 0, 0)


def lexing_from_string(s: bytes) -> Lexbuf:
    """Lexing.from_string: the whole string, no refill, the first line's start"""
    return Lexbuf(_lexbuf_no_refill, s, len(s), 0, _lexbuf_zero_pos(), _lexbuf_zero_pos(), 0, [], 0)


def lexing_from_channel(ic: In_channel) -> Lexbuf:
    """Lexing.from_channel: the bytes the channel has left, from where it is"""
    return Lexbuf(_lexbuf_no_refill, ic.data[ic.pos:], len(ic.data) - ic.pos, 0, _lexbuf_zero_pos(), _lexbuf_zero_pos(), ic.pos, [], 0)


def lexing_from_function(f: Callable[[bytearray], int]) -> Lexbuf:
    """Lexing.from_function, simplified: f fills a bytearray and gives how many bytes it put there (0 is the
    end). OCaml's f is given the bytes and the room left; a bytes cannot be filled here, so the buffer is a
    bytearray and the count is all the function gives."""
    lb = Lexbuf(_lexbuf_no_refill, b"", 0, 0, _lexbuf_zero_pos(), _lexbuf_zero_pos(), 0, [], 0)

    def refill(l: Lexbuf) -> None:
        buf = bytearray(4096)
        k = f(buf)
        if k < 0:
            k = 0
        if k > 4096:
            k = 4096
        l.lex_buffer = l.lex_buffer + bytes(buf[:k])
        l.lex_buffer_len = len(l.lex_buffer)

    lb.refill_buff = refill
    return lb


def lexeme(lb: Lexbuf) -> bytes:
    return lb.lex_buffer[lb.lex_start_pos : lb.lex_curr_pos]


def lexeme_char(lb: Lexbuf, i: int) -> int:
    return lb.lex_buffer[lb.lex_start_pos + i]


def lexeme_length(lb: Lexbuf) -> int:
    return lb.lex_curr_pos - lb.lex_start_pos


def lexing_lexeme(lb: Lexbuf) -> bytes:
    return lexeme(lb)


def lexing_lexeme_char(lb: Lexbuf, i: int) -> int:
    return lexeme_char(lb, i)


def lexing_lexeme_length(lb: Lexbuf) -> int:
    return lexeme_length(lb)


def lexing_set_filename(lb: Lexbuf, fname: bytes) -> None:
    p = lb.lex_curr_p
    lb.lex_curr_p = Position(fname, p.pos_lnum, p.pos_bol, p.pos_cnum)


def lexing_set_curr_p(lb: Lexbuf, p: Position) -> None:
    lb.lex_curr_p = p


def lexing_new_line(lb: Lexbuf) -> None:
    """Lexing.new_line: the line after the one the buffer is at; only where positions are tracked"""
    p = lb.lex_curr_p
    if p.pos_cnum >= 0:
        lb.lex_curr_p = Position(p.pos_fname, p.pos_lnum + 1, p.pos_cnum, p.pos_cnum)


# -- Format: OCaml's pretty-printer, after stdlib/format.ml --------------------
#
# Material is queued, not written as it comes: a box's width is known only when the box closes, and each break in
# it then decides between its spaces and a newline indented by the box's width plus the break's offset. The margin
# is 78 and the greatest indentation 68, as OCaml's. A break or a box keeps a negative total as its size until it
# closes, when the totals' difference gives the width it held.

_FMT_INFINITY = 1000000010
_FMT_UNKNOWN = -1

_FMT_TEXT = 0
_FMT_BREAK = 1
_FMT_BEGIN = 2
_FMT_END = 3
_FMT_NEWLINE = 4
_FMT_IF_NEWLINE = 5

_PP_HBOX = 0
_PP_VBOX = 1
_PP_HVBOX = 2
_PP_HOVBOX = 3
_PP_BOX = 4
_PP_FITS = 5

_FMT_STDOUT = 1
_FMT_STDERR = 2


@dataclass(slots=True)
class FmtElem:
    """One queued thing to print: a size (negative while its box is open, -1 unknown), a kind, and what a text
    or a break needs. A break's width is what it prints on the same line, its offset what a newline adds."""

    size: int
    kind: int
    length: int
    text: bytes
    width: int
    offset: int
    box_type: int
    indent: int


@dataclass(slots=True)
class FmtScan:
    """Where a break or an open box was queued, to give it its size when the next one comes"""
    left_total: int
    elem: FmtElem


@dataclass(slots=True)
class FmtFormat:
    """An open box: how it breaks, and the width its new lines are indented by"""
    box_type: int
    width: int


@dataclass(slots=True)
class Formatter:
    data: bytearray
    dest: int
    margin: int
    min_space_left: int
    max_indent: int
    space_left: int
    current_indent: int
    is_new_line: bool
    left_total: int
    right_total: int
    curr_depth: int
    max_boxes: int
    ellipsis: bytes
    queue: list[FmtElem]
    qhead: int
    scan_stack: list[FmtScan]
    format_stack: list[FmtFormat]


def _fmt_elem(size: int, kind: int, length: int) -> FmtElem:
    return FmtElem(size, kind, length, b"", 0, 0, 0, 0)


def _fmt_init_scan(f: Formatter) -> None:
    f.scan_stack.clear()
    f.scan_stack.append(FmtScan(-1, _fmt_elem(_FMT_UNKNOWN, _FMT_TEXT, 0)))


def _fmt_make(dest: int) -> Formatter:
    """OCaml's pp_make_formatter: the queue holds the system's box, one always open, and the scan stack its
    place"""
    queue: list[FmtElem] = []
    scan: list[FmtScan] = []
    stack: list[FmtFormat] = []
    f = Formatter(bytearray(), dest, 78, 10, 68, 78, 0, True, 1, 1, 1, 0x3FFFFFFFFFFFFFFF, b".", queue, 0, scan, stack)
    sys_tok = FmtElem(_FMT_UNKNOWN, _FMT_BEGIN, 0, b"", 0, 0, _PP_HOVBOX, 0)
    f.queue.append(sys_tok)
    _fmt_init_scan(f)
    f.scan_stack.append(FmtScan(1, sys_tok))
    return f


_STD_FORMATTER = _fmt_make(_FMT_STDOUT)
_ERR_FORMATTER = _fmt_make(_FMT_STDERR)


def _fmt_write(f: Formatter, s: bytes) -> None:
    if len(s) == 0:
        return
    if f.dest == _FMT_STDOUT:
        print(s.decode("utf-8", "surrogateescape"), end="")
    elif f.dest == _FMT_STDERR:
        print(s.decode("utf-8", "surrogateescape"), end="", file=sys.stderr)
    else:
        f.data.extend(s)


def _fmt_peek(f: Formatter) -> FmtElem | None:
    if f.qhead < len(f.queue):
        return f.queue[f.qhead]
    return None


def _fmt_take(f: Formatter) -> FmtElem | None:
    if f.qhead < len(f.queue):
        e = f.queue[f.qhead]
        f.qhead += 1
        return e
    return None


def _fmt_enqueue(f: Formatter, e: FmtElem) -> None:
    f.right_total += e.length
    f.queue.append(e)


def _fmt_clear_queue(f: Formatter) -> None:
    f.left_total = 1
    f.right_total = 1
    f.queue.clear()
    f.qhead = 0


def _fmt_set_size(f: Formatter, ty: bool) -> None:
    if not f.scan_stack:
        return
    top = f.scan_stack[-1]
    size = top.elem.size
    if top.left_total < f.left_total:
        _fmt_init_scan(f)
        return
    if top.elem.kind == _FMT_BREAK:
        if ty:
            top.elem.size = f.right_total + size
            f.scan_stack.pop()
    elif top.elem.kind == _FMT_BEGIN:
        if not ty:
            top.elem.size = f.right_total + size
            f.scan_stack.pop()


def _fmt_scan_push(f: Formatter, b: bool, e: FmtElem) -> None:
    _fmt_enqueue(f, e)
    if b:
        _fmt_set_size(f, True)
    f.scan_stack.append(FmtScan(f.right_total, e))


def _fmt_format_text(f: Formatter, size: int, text: bytes) -> None:
    f.space_left -= size
    _fmt_write(f, text)
    f.is_new_line = False


def _fmt_break_new_line(f: Formatter, width: int, offset: int) -> None:
    _fmt_write(f, b"\n")
    f.is_new_line = True
    indent = f.margin - width + offset
    real_indent = f.max_indent if indent > f.max_indent else indent
    f.current_indent = real_indent
    f.space_left = f.margin - f.current_indent
    _fmt_write(f, b" " * f.current_indent)


def _fmt_break_line(f: Formatter, width: int) -> None:
    _fmt_break_new_line(f, width, 0)


def _fmt_break_same_line(f: Formatter, width: int) -> None:
    f.space_left -= width
    _fmt_write(f, b" " * width)


def _fmt_force_break_line(f: Formatter) -> None:
    if not f.format_stack:
        _fmt_write(f, b"\n")
        return
    top = f.format_stack[-1]
    if top.width > f.space_left:
        if top.box_type == _PP_FITS or top.box_type == _PP_HBOX:
            return
        _fmt_break_line(f, top.width)


def _fmt_skip_token(f: Formatter) -> None:
    e = _fmt_take(f)
    if e is None:
        return
    f.left_total -= e.length
    f.space_left += e.size


def _fmt_format_token(f: Formatter, size: int, e: FmtElem) -> None:
    if e.kind == _FMT_TEXT:
        _fmt_format_text(f, size, e.text)
    elif e.kind == _FMT_BEGIN:
        insertion_point = f.margin - f.space_left
        if insertion_point > f.max_indent:
            _fmt_force_break_line(f)
        width = f.space_left - e.indent
        box_type = e.box_type
        if box_type != _PP_VBOX:
            if size > f.space_left:
                box_type = e.box_type
            else:
                box_type = _PP_FITS
        f.format_stack.append(FmtFormat(box_type, width))
    elif e.kind == _FMT_END:
        if f.format_stack:
            f.format_stack.pop()
    elif e.kind == _FMT_NEWLINE:
        if f.format_stack:
            _fmt_break_line(f, f.format_stack[-1].width)
        else:
            _fmt_write(f, b"\n")
    elif e.kind == _FMT_IF_NEWLINE:
        if f.current_indent != f.margin - f.space_left:
            _fmt_skip_token(f)
    elif e.kind == _FMT_BREAK:
        if not f.format_stack:
            return
        top = f.format_stack[-1]
        if top.box_type == _PP_HOVBOX:
            if size > f.space_left:
                _fmt_break_new_line(f, top.width, e.offset)
            else:
                _fmt_break_same_line(f, e.width)
        elif top.box_type == _PP_BOX:
            if f.is_new_line:
                _fmt_break_same_line(f, e.width)
            elif size > f.space_left:
                _fmt_break_new_line(f, top.width, e.offset)
            elif f.current_indent > f.margin - top.width + e.offset:
                _fmt_break_new_line(f, top.width, e.offset)
            else:
                _fmt_break_same_line(f, e.width)
        elif top.box_type == _PP_HVBOX:
            _fmt_break_new_line(f, top.width, e.offset)
        elif top.box_type == _PP_FITS:
            _fmt_break_same_line(f, e.width)
        elif top.box_type == _PP_VBOX:
            _fmt_break_new_line(f, top.width, e.offset)
        else:
            _fmt_break_same_line(f, e.width)


def _fmt_advance_left(f: Formatter) -> None:
    while True:
        e = _fmt_peek(f)
        if e is None:
            return
        pending = f.right_total - f.left_total
        if e.size >= 0 or pending >= f.space_left:
            _fmt_take(f)
            size = e.size if e.size >= 0 else _FMT_INFINITY
            _fmt_format_token(f, size, e)
            f.left_total += e.length
        else:
            return


def _fmt_enqueue_string_as(f: Formatter, size: int, s: bytes) -> None:
    e = FmtElem(size, _FMT_TEXT, size, s, 0, 0, 0, 0)
    _fmt_enqueue(f, e)
    _fmt_advance_left(f)


def _fmt_enqueue_string(f: Formatter, s: bytes) -> None:
    _fmt_enqueue_string_as(f, len(s), s)


def format_pp_open_box_gen(f: Formatter, indent: int, br_ty: int) -> None:
    f.curr_depth += 1
    if f.curr_depth < f.max_boxes:
        e = FmtElem(-f.right_total, _FMT_BEGIN, 0, b"", 0, 0, br_ty, indent)
        _fmt_scan_push(f, False, e)
    elif f.curr_depth == f.max_boxes:
        _fmt_enqueue_string(f, f.ellipsis)


def format_pp_open_hbox(f: Formatter) -> None:
    format_pp_open_box_gen(f, 0, _PP_HBOX)


def format_pp_open_vbox(f: Formatter, indent: int) -> None:
    format_pp_open_box_gen(f, indent, _PP_VBOX)


def format_pp_open_hvbox(f: Formatter, indent: int) -> None:
    format_pp_open_box_gen(f, indent, _PP_HVBOX)


def format_pp_open_hovbox(f: Formatter, indent: int) -> None:
    format_pp_open_box_gen(f, indent, _PP_HOVBOX)


def format_pp_open_box(f: Formatter, indent: int) -> None:
    format_pp_open_box_gen(f, indent, _PP_BOX)


def format_pp_close_box(f: Formatter) -> None:
    if f.curr_depth > 1:
        if f.curr_depth < f.max_boxes:
            _fmt_enqueue(f, _fmt_elem(0, _FMT_END, 0))
            _fmt_set_size(f, True)
            _fmt_set_size(f, False)
        f.curr_depth -= 1


def format_pp_print_string(f: Formatter, s: bytes) -> None:
    if f.curr_depth < f.max_boxes:
        _fmt_enqueue_string_as(f, len(s), s)


def format_pp_print_bytes(f: Formatter, s: bytes) -> None:
    if f.curr_depth < f.max_boxes:
        _fmt_enqueue_string_as(f, len(s), s)


def format_pp_print_int(f: Formatter, n: int) -> None:
    format_pp_print_string(f, string_of_int(n))


def format_pp_print_bool(f: Formatter, b: bool) -> None:
    format_pp_print_string(f, string_of_bool(b))


def format_pp_print_char(f: Formatter, c: int) -> None:
    if f.curr_depth < f.max_boxes:
        _fmt_enqueue_string_as(f, 1, bytes([c]))


def format_pp_print_float(f: Formatter, x: float) -> None:
    format_pp_print_string(f, _ocaml_string_of_float(x))


def format_pp_print_break(f: Formatter, n: int, k: int = 0) -> None:
    if f.curr_depth < f.max_boxes:
        _fmt_scan_push(f, True, FmtElem(-f.right_total, _FMT_BREAK, n, b"", n, k, 0, 0))


def format_pp_print_space(f: Formatter) -> None:
    format_pp_print_break(f, 1, 0)


def format_pp_print_cut(f: Formatter) -> None:
    format_pp_print_break(f, 0, 0)


def format_pp_force_newline(f: Formatter) -> None:
    if f.curr_depth < f.max_boxes:
        _fmt_enqueue(f, _fmt_elem(0, _FMT_NEWLINE, 0))
        _fmt_advance_left(f)


def format_pp_print_if_newline(f: Formatter) -> None:
    if f.curr_depth < f.max_boxes:
        _fmt_enqueue(f, _fmt_elem(0, _FMT_IF_NEWLINE, 0))
        _fmt_advance_left(f)


def _fmt_rinit(f: Formatter) -> None:
    _fmt_clear_queue(f)
    _fmt_init_scan(f)
    f.format_stack.clear()
    f.current_indent = 0
    f.curr_depth = 0
    f.space_left = f.margin
    format_pp_open_box_gen(f, 0, _PP_HOVBOX)


def _fmt_flush_queue(f: Formatter, end_with_newline: bool) -> None:
    while f.curr_depth > 1:
        format_pp_close_box(f)
    f.right_total = _FMT_INFINITY
    _fmt_advance_left(f)
    if end_with_newline:
        _fmt_write(f, b"\n")
    _fmt_rinit(f)


def format_pp_print_flush(f: Formatter) -> None:
    _fmt_flush_queue(f, False)


def format_pp_print_newline(f: Formatter) -> None:
    _fmt_flush_queue(f, True)


def format_pp_print_endline(f: Formatter) -> None:
    _fmt_write(f, b"\n")


def format_pp_print_string_if_newline(f: Formatter, s: bytes, a: int, b: int) -> None:
    _fmt_write(f, s)


def _fmt_limit(n: int) -> int:
    return n if n < _FMT_INFINITY else _FMT_INFINITY - 1


def format_pp_set_min_space_left(f: Formatter, n: int) -> None:
    if n >= 1:
        f.min_space_left = _fmt_limit(n)
        f.max_indent = f.margin - f.min_space_left
        _fmt_rinit(f)


def format_pp_set_max_indent(f: Formatter, n: int) -> None:
    if n > 1:
        format_pp_set_min_space_left(f, f.margin - n)


def format_pp_get_max_indent(f: Formatter) -> int:
    return f.max_indent


def format_pp_set_margin(f: Formatter, n: int) -> None:
    if n >= 1:
        f.margin = _fmt_limit(n)
        if f.max_indent <= f.margin:
            new_max_indent = f.max_indent
        else:
            a = f.margin - f.min_space_left
            b = f.margin // 2
            m = a if a > b else b
            new_max_indent = m if m > 1 else 1
        format_pp_set_max_indent(f, new_max_indent)


def format_pp_get_margin(f: Formatter) -> int:
    return f.margin


# -- the same, on the standard formatter --------------------------------------


def format_open_box(indent: int) -> None:
    format_pp_open_box(_STD_FORMATTER, indent)


def format_open_hbox() -> None:
    format_pp_open_hbox(_STD_FORMATTER)


def format_open_vbox(indent: int) -> None:
    format_pp_open_vbox(_STD_FORMATTER, indent)


def format_open_hvbox(indent: int) -> None:
    format_pp_open_hvbox(_STD_FORMATTER, indent)


def format_open_hovbox(indent: int) -> None:
    format_pp_open_hovbox(_STD_FORMATTER, indent)


def format_close_box() -> None:
    format_pp_close_box(_STD_FORMATTER)


def format_print_string(s: bytes) -> None:
    format_pp_print_string(_STD_FORMATTER, s)


def format_print_bytes(b: bytes) -> None:
    format_pp_print_bytes(_STD_FORMATTER, b)


def format_print_int(n: int) -> None:
    format_pp_print_int(_STD_FORMATTER, n)


def format_print_float(x: float) -> None:
    format_pp_print_float(_STD_FORMATTER, x)


def format_print_bool(b: bool) -> None:
    format_pp_print_bool(_STD_FORMATTER, b)


def format_print_char(c: int) -> None:
    format_pp_print_char(_STD_FORMATTER, c)


def format_print_newline() -> None:
    format_pp_print_newline(_STD_FORMATTER)


def format_print_flush() -> None:
    format_pp_print_flush(_STD_FORMATTER)


def format_print_space() -> None:
    format_pp_print_space(_STD_FORMATTER)


def format_print_cut() -> None:
    format_pp_print_cut(_STD_FORMATTER)


def format_print_break(n: int, k: int) -> None:
    format_pp_print_break(_STD_FORMATTER, n, k)


def format_print_if_newline() -> None:
    format_pp_print_if_newline(_STD_FORMATTER)


def format_force_newline() -> None:
    format_pp_force_newline(_STD_FORMATTER)


def format_print_endline() -> None:
    format_pp_print_endline(_STD_FORMATTER)


def format_set_margin(n: int) -> None:
    format_pp_set_margin(_STD_FORMATTER, n)


def format_get_margin() -> int:
    return format_pp_get_margin(_STD_FORMATTER)


def format_set_max_indent(n: int) -> None:
    format_pp_set_max_indent(_STD_FORMATTER, n)


def format_get_max_indent() -> int:
    return format_pp_get_max_indent(_STD_FORMATTER)


# -- printf: a format read at run time (Printf.sprintf with a format variable) --


def _printf_pad(data: bytes, width: int, minus: bool) -> bytes:
    if len(data) >= width:
        return data
    pad = b" " * (width - len(data))
    return data + pad if minus else pad + data


def _printf_int(conv: str, v: int, flags: str, width: int, prec: int, bits: int) -> bytes:
    """%d %i %u %x %X %o, by C's rules: %u and the unsigned ones see the pattern of so many bits as unsigned"""
    if conv in ("d", "i"):
        neg = v < 0
        mag = v
    else:
        neg = False
        mag = v if v >= 0 else v & (0x7FFFFFFFFFFFFFFF if bits >= 63 else (1 << bits) - 1)
    if neg:
        digits = str(v)[1:]
    elif bits == 64 and v < 0:
        digits = format_unsigned64("", "d" if conv == "u" else conv, v).decode()
    elif conv == "x":
        digits = format(mag, "x")
    elif conv == "X":
        digits = format(mag, "X")
    elif conv == "o":
        digits = format(mag, "o")
    else:
        digits = str(mag)
    if prec >= 0 and len(digits) < prec:
        digits = "0" * (prec - len(digits)) + digits
    prefix = ""
    if "#" in flags:
        if conv == "x" and mag != 0:
            prefix = "0x"
        elif conv == "X" and mag != 0:
            prefix = "0X"
        elif conv == "o" and not digits.startswith("0"):
            digits = "0" + digits
    if neg:
        sign = "-"
    elif "+" in flags:
        sign = "+"
    elif " " in flags:
        sign = " "
    else:
        sign = ""
    body = sign + prefix + digits
    if len(body) >= width:
        return body.encode()
    if "-" in flags:
        return (body + " " * (width - len(body))).encode()
    if "0" in flags and prec < 0:
        return (sign + prefix + "0" * (width - len(body)) + digits).encode()
    return (" " * (width - len(body)) + body).encode()


def _printf_float(conv: str, x: float, flags: str, width: int, prec: int) -> bytes:
    spec = flags
    if width > 0:
        spec += str(width)
    if prec >= 0:
        spec += "." + str(prec)
    return _float_conv(spec, conv, x).encode()


def printf_bytes(fmt: bytes, args: list[object]) -> bytes:
    """A format read at run time: flags -+ #0, width, .precision, and the usual conversions"""
    out = bytearray()
    i = 0
    ai = 0
    n = len(fmt)
    while i < n:
        c = fmt[i]
        if c != 37:
            out.append(c)
            i += 1
            continue
        i += 1
        if i >= n:
            raise InvalidArgument(b"printf")
        start = i
        while i < n and fmt[i] in b"-+ #0":
            i += 1
        flags = fmt[start:i].decode()
        width = 0
        while i < n and 48 <= fmt[i] <= 57:
            width = width * 10 + fmt[i] - 48
            i += 1
        prec = -1
        if i < n and fmt[i] == 46:
            i += 1
            prec = 0
            while i < n and 48 <= fmt[i] <= 57:
                prec = prec * 10 + fmt[i] - 48
                i += 1
        # (an int64's, int32's or nativeint's conversion: %Ld, %lx, %nd)
        bits = 63
        if i + 1 < n and fmt[i] in b"Lln" and fmt[i + 1] in b"diuxXo":
            bits = 32 if fmt[i] == 108 else 64
            i += 1
        if i >= n:
            raise InvalidArgument(b"printf")
        conv = chr(fmt[i])
        i += 1
        if conv == "%":
            out.append(37)
            continue
        if conv == "!":
            continue
        if ai >= len(args):
            raise InvalidArgument(b"printf")
        a = args[ai]
        ai += 1
        if conv == "s" or conv == "S":
            if isinstance(a, bytes):
                s = a[:prec] if prec >= 0 else a
                if conv == "S":
                    s = string_quoted(s)
                out.extend(_printf_pad(s, width, "-" in flags))
            elif isinstance(a, bytearray):
                s = bytes(a[:prec]) if prec >= 0 else bytes(a)
                if conv == "S":
                    s = string_quoted(s)
                out.extend(_printf_pad(s, width, "-" in flags))
            else:
                raise InvalidArgument(b"printf")
        elif conv == "c":
            if isinstance(a, bool):
                raise InvalidArgument(b"printf")
            elif isinstance(a, int):
                out.extend(_printf_pad(string_of_char(a), width, "-" in flags))
            else:
                raise InvalidArgument(b"printf")
        elif conv == "C":
            if isinstance(a, bool):
                raise InvalidArgument(b"printf")
            elif isinstance(a, int):
                out.extend(_printf_pad(char_quoted(a), width, "-" in flags))
            else:
                raise InvalidArgument(b"printf")
        elif conv == "b" or conv == "B":
            if isinstance(a, bool):
                out.extend(_printf_pad(string_of_bool(a), width, "-" in flags))
            else:
                raise InvalidArgument(b"printf")
        elif conv == "d" or conv == "i" or conv == "u" or conv == "x" or conv == "X" or conv == "o":
            if isinstance(a, bool):
                raise InvalidArgument(b"printf")
            elif isinstance(a, int):
                out.extend(_printf_int(conv, a, flags, width, prec, bits))
            else:
                raise InvalidArgument(b"printf")
        elif conv == "f" or conv == "g" or conv == "e" or conv == "h" or conv == "E" or conv == "G" or conv == "F" or conv == "H":
            if isinstance(a, float):
                out.extend(_printf_float(conv, a, flags, width, prec))
            else:
                raise InvalidArgument(b"printf")
        else:
            raise InvalidArgument(b"printf")
    return bytes(out)


def printf_one(fmt: bytes, a: object) -> bytes:
    return printf_bytes(fmt, [a])


# -- Format's format strings, read at run time ---------------------------------
#
# The bytes of a Format format value: its @ directives drive the boxes and breaks of the formatter, and its %
# conversions take values from the list. `@[` opens the box its <...> names ("hov", "hv", "v", "h", "b", or none
# for the box type) with the indent after it; `@]` closes it; `@,` and `@ ` are a cut and a space; `@;` is a
# break of one space (or `@;<w o>`); `@.` flushes with a newline; `@?` flushes; `@\n` forces a newline; `@@` and
# `@%` are a literal @ and %. %a, %t and %T would have to call a printer, which a value of any type cannot be
# here, so they raise Invalid_argument.


def _fmt_int_of_bytes(s: bytes) -> int:
    neg = s[:1] == b"-"
    t = s[1:] if neg else s
    v = 0
    for c in t:
        v = v * 10 + (c - 48)
    return -v if neg else v


def _fmt_open_box_of_string(spec: bytes) -> tuple[int, int]:
    """open_box_of_string: the text between @[ and its >, as the box type and the indent"""
    n = len(spec)
    if n == 0:
        return (0, _PP_BOX)
    i = 0
    while i < n and (spec[i] == 32 or spec[i] == 9):
        i += 1
    wstart = i
    while i < n and 97 <= spec[i] <= 122:
        i += 1
    box_name = spec[wstart:i]
    while i < n and (spec[i] == 32 or spec[i] == 9):
        i += 1
    nstart = i
    if i < n and spec[i] == 45:
        i += 1
    while i < n and 48 <= spec[i] <= 57:
        i += 1
    indent = _fmt_int_of_bytes(spec[nstart:i]) if nstart < i else 0
    while i < n and (spec[i] == 32 or spec[i] == 9):
        i += 1
    if i != n:
        raise Failure(b"invalid box description")
    if box_name == b"" or box_name == b"b":
        box_type = _PP_BOX
    elif box_name == b"h":
        box_type = _PP_HBOX
    elif box_name == b"v":
        box_type = _PP_VBOX
    elif box_name == b"hv":
        box_type = _PP_HVBOX
    elif box_name == b"hov":
        box_type = _PP_HOVBOX
    else:
        raise Failure(b"invalid box description")
    return (indent, box_type)


def _fmt_break_of_bytes(spec: bytes) -> tuple[int, int]:
    """the width and offset of @;<w o>, or one space and none"""
    parts: list[bytes] = []
    i = 0
    n = len(spec)
    while i < n and len(parts) < 2:
        while i < n and (spec[i] == 32 or spec[i] == 9):
            i += 1
        start = i
        if i < n and spec[i] == 45:
            i += 1
        while i < n and 48 <= spec[i] <= 57:
            i += 1
        if start < i:
            parts.append(spec[start:i])
        else:
            break
    if len(parts) == 0:
        return (1, 0)
    if len(parts) == 1:
        return (_fmt_int_of_bytes(parts[0]), 0)
    return (_fmt_int_of_bytes(parts[0]), _fmt_int_of_bytes(parts[1]))


def _fmt_emit(f: Formatter, fmt: bytes, args: list[object]) -> None:
    """A Format format value's bytes, read at run time"""
    i = 0
    ai = 0
    n = len(fmt)
    text = bytearray()
    while i < n:
        c = fmt[i]
        if c == 37:
            if len(text) > 0:
                format_pp_print_string(f, bytes(text))
                text.clear()
            i += 1
            start = i
            while i < n and fmt[i] in b"-+ #0":
                i += 1
            while i < n and 48 <= fmt[i] <= 57:
                i += 1
            if i < n and fmt[i] == 46:
                i += 1
                while i < n and 48 <= fmt[i] <= 57:
                    i += 1
            if i + 1 < n and fmt[i] in b"Lln" and fmt[i + 1] in b"diuxXo":
                i += 1
            if i >= n:
                raise InvalidArgument(b"printf")
            conv = chr(fmt[i])
            i += 1
            if conv == "%":
                text.append(37)
                continue
            if conv == "!":
                continue
            if conv == "a" or conv == "t" or conv == "T":
                raise InvalidArgument(b"printf")
            if ai >= len(args):
                raise InvalidArgument(b"printf")
            a = args[ai]
            ai += 1
            format_pp_print_string(f, printf_bytes(b"%" + fmt[start:i], [a]))
        elif c == 64:
            if len(text) > 0:
                format_pp_print_string(f, bytes(text))
                text.clear()
            i += 1
            if i >= n:
                text.append(64)
                break
            d = fmt[i]
            if d == 91:
                i += 1
                indent = 0
                box_type = _PP_BOX
                if i < n and fmt[i] == 60:
                    j = i + 1
                    while j < n and fmt[j] != 62:
                        j += 1
                    if j < n:
                        indent, box_type = _fmt_open_box_of_string(fmt[i + 1 : j])
                        i = j + 1
                format_pp_open_box_gen(f, indent, box_type)
            elif d == 93:
                i += 1
                format_pp_close_box(f)
            elif d == 59:
                i += 1
                if i < n and fmt[i] == 60:
                    j = i + 1
                    while j < n and fmt[j] != 62:
                        j += 1
                    if j < n:
                        w, k = _fmt_break_of_bytes(fmt[i + 1 : j])
                        i = j + 1
                        format_pp_print_break(f, w, k)
                    else:
                        format_pp_print_break(f, 1, 0)
                else:
                    format_pp_print_break(f, 1, 0)
            elif d == 44:
                i += 1
                format_pp_print_break(f, 0, 0)
            elif d == 32:
                i += 1
                format_pp_print_break(f, 1, 0)
            elif d == 46:
                i += 1
                format_pp_print_newline(f)
            elif d == 63:
                i += 1
                format_pp_print_flush(f)
            elif d == 10:
                i += 1
                format_pp_force_newline(f)
            elif d == 64:
                i += 1
                text.append(64)
            elif d == 37:
                if i + 1 < n and fmt[i + 1] == 37:
                    i += 2
                    text.append(37)
                else:
                    i += 1
                    text.append(64)
            elif d == 123:
                i += 1
                if i < n and fmt[i] == 60:
                    j = i + 1
                    while j < n and fmt[j] != 62:
                        j += 1
                    if j < n:
                        i = j + 1
            elif d == 125:
                i += 1
            elif d == 60:
                i += 1
                j = i
                while j < n and fmt[j] != 62:
                    j += 1
                if j < n:
                    i = j + 1
                else:
                    text.append(64)
                    text.append(60)
            else:
                i += 1
                text.append(64)
                text.append(d)
        else:
            text.append(c)
            i += 1
    if len(text) > 0:
        format_pp_print_string(f, bytes(text))


def format_printf(fmt: bytes, args: list[object]) -> None:
    """OCaml's Format.printf, with the queue flushed at the end of the call: Snakehead has no at_exit, so
    output left pending would be lost. A format ending in @. / @? (the usual case) is the same as OCaml's."""
    _fmt_emit(_STD_FORMATTER, fmt, args)
    format_pp_print_flush(_STD_FORMATTER)


def format_eprintf(fmt: bytes, args: list[object]) -> None:
    _fmt_emit(_ERR_FORMATTER, fmt, args)
    format_pp_print_flush(_ERR_FORMATTER)


def format_fprintf(f: Formatter, fmt: bytes, args: list[object]) -> None:
    _fmt_emit(f, fmt, args)


def format_asprintf(fmt: bytes, args: list[object]) -> bytes:
    f = _fmt_make(0)
    _fmt_emit(f, fmt, args)
    format_pp_print_flush(f)
    return bytes(f.data)


# -- OCaml's 63-bit int arithmetic ----------------------------------------------


def int_wrap(n: int) -> int:
    """The low 63 bits, the highest of them the sign"""
    return (n & 0x7FFFFFFFFFFFFFFF ^ 0x4000000000000000) - 0x4000000000000000


def int_add(a: int, b: int) -> int:
    r = a + b
    return r if -0x4000000000000000 <= r <= 0x3FFFFFFFFFFFFFFF else int_wrap(r)


def int_sub(a: int, b: int) -> int:
    r = a - b
    return r if -0x4000000000000000 <= r <= 0x3FFFFFFFFFFFFFFF else int_wrap(r)


def int_mul(a: int, b: int) -> int:
    """The low 63 bits of the product (the compiler works out no more of it), the highest of them the sign"""
    return (a * b & 0x7FFFFFFFFFFFFFFF ^ 0x4000000000000000) - 0x4000000000000000


def int_lsl(a: int, n: int) -> int:
    return (a << (n & 63) & 0x7FFFFFFFFFFFFFFF ^ 0x4000000000000000) - 0x4000000000000000


def int_asr(a: int, n: int) -> int:
    return int_wrap(a) >> (n & 63)


def int_neg(a: int) -> int:
    return int_wrap(-a)


def int_abs(a: int) -> int:
    return a if a >= 0 else int_wrap(-a)


def int_succ(a: int) -> int:
    return int_wrap(a + 1)


def int_pred(a: int) -> int:
    return int_wrap(a - 1)


def bool_of_string(s: bytes) -> bool:
    if s == b"true":
        return True
    if s == b"false":
        return False
    raise InvalidArgument(b"bool_of_string")


def sys_rename(a: bytes, b: bytes) -> None:
    try:
        os.replace(a.decode("utf-8", "surrogateescape"), b.decode("utf-8", "surrogateescape"))
    except OSError as e:
        raise SysError(os.strerror(e.errno or 0).encode()) from e


def sys_rmdir(path: bytes) -> None:
    try:
        os.rmdir(path.decode("utf-8", "surrogateescape"))
    except OSError as e:
        raise _sys_error(path, e) from e


def sys_mkdir(path: bytes, mode: int) -> None:
    try:
        os.mkdir(path.decode("utf-8", "surrogateescape"), mode)
    except OSError as e:
        raise _sys_error(path, e) from e


def sys_getenv(name: bytes) -> bytes:
    v = sys_getenv_opt(name)
    if v is None:
        raise NotFound()
    return v.v


def digest_file(path: bytes) -> bytes:
    return digest_string(read_file(path))


# (as POSIX' shells read it: within ' and ', a ' itself between them; as a C program of Windows reads its command line: a " after
# a \\, and the \\ before one twice)
def filename_quote(s: bytes) -> bytes:
    if not sys_win32():
        return b"'" + s.replace(b"'", b"'\\''") + b"'"
    b = bytearray(b'"')
    slashes = 0
    for c in s:
        if c == 92:
            slashes += 1
            continue
        b.extend(b"\\" * (2 * slashes + 1 if c == 34 else slashes))
        slashes = 0
        b.append(c)
    b.extend(b"\\" * (2 * slashes))
    b.append(34)
    return bytes(b)


# (for cmd.exe: the whole within " and ", which it strips; what it reads itself after a ^, but in the program's name)
def _quote_cmd(cmd: bytes, args: Cons[bytes] | None) -> bytes:
    name = cmd.replace(b"/", b"\\")
    if b'"' in name or b"%" in name:
        raise Failure(b"Filename.quote_command: bad file name " + name)
    b = bytearray(b'"')
    b.extend(b'"' + name + b'"' if b" " in name else name)
    while args is not None:
        b.append(32)
        for c in filename_quote(args.head):
            if c in b'()!^%"<>&|':
                b.append(94)
            b.append(c)
        args = args.tail
    b.append(34)
    return bytes(b)


def filename_quote_command(cmd: bytes, args: Cons[bytes] | None) -> bytes:
    if sys_win32():
        return _quote_cmd(cmd, args)
    b = bytearray(filename_quote(cmd))
    while args is not None:
        b.extend(b" ")
        b.extend(filename_quote(args.head))
        args = args.tail
    return bytes(b)


def filename_null() -> bytes:
    return b"NUL" if sys_win32() else b"/dev/null"


def sys_win32() -> bool:
    return sys.platform == "win32"


def filename_is_implicit(n: bytes) -> bool:
    if sys_win32():
        m = n.replace(b"\\", b"/")
        return filename_is_relative(n) and not m.startswith(b"./") and not m.startswith(b"../")
    return not n.startswith(b"/") and not n.startswith(b"./") and not n.startswith(b"../")


def filename_get_temp_dir_name() -> bytes:
    v = sys_getenv_opt(b"TEMP" if sys_win32() else b"TMPDIR")
    return v.v if v is not None else b"." if sys_win32() else b"/tmp"


_temp_count: Ref[int] = Ref(0)


def filename_temp_file(prefix: bytes, suffix: bytes) -> bytes:
    while True:
        _temp_count.v += 1
        name = prefix + format(random_bits() & 0xFFFFFF, "06x").encode() + str(_temp_count.v).encode() + suffix
        path = filename_concat(filename_get_temp_dir_name(), name)
        try:
            os.close(os.open(path.decode("utf-8", "surrogateescape"), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600))
            return path
        except FileExistsError:
            pass
        except OSError as e:
            raise _sys_error(path, e) from e


def random_bits() -> int:
    n = 0
    for x in os.urandom(4):
        n = n << 8 | x
    return n & 0x3FFFFFFF


def print_newline() -> None:
    print("", flush=True)


def uchar_of_int(n: int) -> int:
    if not uchar_is_valid(n):
        raise InvalidArgument(b"Uchar.of_int")
    return n


def prerr_newline() -> None:
    print("", file=sys.stderr, flush=True)


def float_round(x: float) -> float:
    if not abs(x) < 4503599627370496.0:
        return x
    r = float(math.floor(abs(x)))
    if abs(x) - r >= 0.5:
        r += 1.0
    return math.copysign(r, x)


def float_max(a: float, b: float) -> float:
    if a != a or b != b:
        return float("nan")
    return a if a > b else b


def int64_float_of_bits(n: int) -> float:
    return struct.unpack("<d", struct.pack("<q", n))[0]


def option_to_result[A, E](none: E, o: Some[A] | None) -> Ok[A] | Error[E]:
    if o is None:
        return Error(none)
    return Ok(o.v)


def string_is_valid_utf_8(s: bytes) -> bool:
    try:
        s.decode("utf-8")
        return True
    except UnicodeDecodeError:
        return False


def uchar_is_valid(n: int) -> bool:
    return 0 <= n <= 0xD7FF or 0xE000 <= n <= 0x10FFFF


def string_rindex_from_opt(s: bytes, i: int, c: int) -> Some[int] | None:
    while i >= 0:
        if s[i] == c:
            return Some(i)
        i -= 1
    return None


def _little(s: bytes, at: int, n: int) -> int:
    if at < 0 or at + n > len(s):
        raise InvalidArgument(b"index out of bounds")
    v = 0
    for k in range(n):
        v |= s[at + k] << (8 * k)
    return v


def string_get_uint16_le(s: bytes, at: int) -> int:
    return _little(s, at, 2)


def string_get_int32_le(s: bytes, at: int) -> int:
    return int32_of_int(_little(s, at, 4))


def string_get_int64_be(s: bytes, at: int) -> int:
    v = 0
    for k in range(8):
        v = v << 8 | s[at + k]
    return int64_wrap(v)


def string_get_int32_be(s: bytes, at: int) -> int:
    return int32_of_int(s[at] << 24 | s[at + 1] << 16 | s[at + 2] << 8 | s[at + 3])


def string_get_int64_le(s: bytes, at: int) -> int:
    v = _little(s, at, 8)
    return int64_wrap(v)


def bytes_get_int32_be(b: bytearray, at: int) -> int:
    return int32_of_int(b[at] << 24 | b[at + 1] << 16 | b[at + 2] << 8 | b[at + 3])


def bytes_set_int32_le(b: bytearray, at: int, n: int) -> None:
    for k in range(4):
        b[at + k] = n >> (8 * k) & 255


def bytes_set_int64_le(b: bytearray, at: int, n: int) -> None:
    for k in range(8):
        b[at + k] = n >> (8 * k) & 255


def bytes_set_int64_be(b: bytearray, at: int, n: int) -> None:
    for k in range(8):
        b[at + k] = n >> (56 - 8 * k) & 255


def bytes_blit_string(s: bytes, i: int, b: bytearray, j: int, n: int) -> None:
    for k in range(n):
        b[j + k] = s[i + k]


def bytes_unsafe_to_string(b: bytearray) -> bytes:
    return bytes(b)


def bytes_to_string(b: bytearray) -> bytes:
    return bytes(b)


def bytes_blit(a: bytearray, i: int, b: bytearray, j: int, n: int) -> None:
    b[j:j + n] = a[i:i + n]


def buffer_sub(b: bytearray, i: int, n: int) -> bytes:
    if i < 0 or n < 0 or i > len(b) - n:
        raise InvalidArgument(b"Buffer.sub")
    return bytes(b[i:i + n])


def buffer_add_utf_8_uchar(b: bytearray, n: int) -> None:
    b.extend(chr(n).encode("utf-8"))


def prerr_string(s: bytes) -> None:
    eprintf_bytes(s)


def buffer_add_subbytes(b: bytearray, s: bytearray, i: int, n: int) -> None:
    b.extend(bytes(s[i:i + n]))


# -- the program's end


_at_exit: list[Callable[[], None]] = []


def at_exit(f: Callable[[], None]) -> None:
    _at_exit.append(f)


def run_at_exit() -> None:
    while len(_at_exit) > 0:
        f = _at_exit.pop()
        f()


# -- the program's own input and output


def flush_std() -> None:
    sys.stdout.flush()
    sys.stderr.flush()


def stdin_all() -> bytes:
    return sys.stdin.buffer.read()


def stdin_line() -> Some[bytes] | None:
    l = sys.stdin.buffer.readline()
    if l == b"":
        return None
    return Some(l[:-1] if l.endswith(b"\n") else l)


def sys_remove(path: bytes) -> None:
    try:
        os.remove(path.decode("utf-8", "surrogateescape"))
    except OSError as e:
        raise _sys_error(path, e) from e


# -- a value as bytes: what the functions that the translator writes for a type stand on (Tree_bytes) --------------------


def tree_int(b: bytearray, n: int) -> None:
    """Seven bits a byte, the low ones first, of 0, -1, 1, -2, ..."""
    n = n << 1 if n >= 0 else ~n << 1 | 1
    while n >= 128:
        b.append(n & 127 | 128)
        n >>= 7
    b.append(n)


def tree_float(b: bytearray, x: float) -> None:
    b.extend(struct.pack("<d", x))


class TreeWriter:
    """What is written: the strings and the nodes, each once and before what has it, and then the whole"""

    def __init__(self, at: bytes) -> None:
        self.at = at   # a string that begins with this directory is of it, wherever the reader has it
        self.out = bytearray()
        self.strings: dict[bytes, int] = {}
        self.nodes: dict[int, int] = {}   # by id(), for all of them live as long as what is written
        self.counts: dict[int, int] = {}

    def string(self, s: bytes) -> int:
        k = self.strings.get(s, -1)
        if k >= 0:
            return k
        k = len(self.strings)
        self.strings[s] = k
        of_dir = len(self.at) > 0 and s.startswith(self.at)
        self.out.append(0)
        self.out.append(1 if of_dir else 0)
        rest = s[len(self.at):] if of_dir else s
        tree_int(self.out, len(rest))
        self.out.extend(rest)
        return k

    def node(self, name: int, kind: int, b: bytearray) -> int:
        k = self.counts.get(kind, 0)
        self.counts[kind] = k + 1
        self.nodes[name] = k
        tree_int(self.out, kind)
        self.out.extend(b)
        return k

    def done(self, b: bytearray) -> bytes:
        tree_int(self.out, 1)
        self.out.extend(b)
        return bytes(self.out)


class TreeReader:
    def __init__(self, at: bytes, data: bytes, start: int) -> None:
        self.at = at
        self.data = data
        self.pos = start
        self.strings: list[bytes] = []

    def number(self) -> int:
        c = self.data[self.pos]
        self.pos += 1
        n = c & 127
        shift = 7
        while c >= 128:
            c = self.data[self.pos]
            self.pos += 1
            n |= (c & 127) << shift
            shift += 7
        return ~(n >> 1) if n & 1 else n >> 1

    def real(self) -> float:
        x: float = struct.unpack("<d", self.data[self.pos:self.pos + 8])[0]
        self.pos += 8
        return x

    def take_string(self) -> None:
        of_dir = self.data[self.pos] == 1
        self.pos += 1
        n = self.number()
        s = self.data[self.pos:self.pos + n]
        self.pos += n
        self.strings.append(self.at + s if of_dir else s)
