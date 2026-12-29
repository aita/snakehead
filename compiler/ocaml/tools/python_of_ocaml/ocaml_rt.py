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
from typing import Any


@dataclass(slots=True, frozen=True)
class Some[T]:
    v: T


@dataclass(slots=True, frozen=True)
class Nil:
    pass


NIL = Nil()


@dataclass(slots=True, frozen=True)
class Cons[T]:
    head: T
    tail: Cons[T] | Nil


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


class Exit(Exception):
    pass


class MatchFailure(Exception):
    pass


class Unreachable(Exception):
    """assert false"""


# -- numbers -------------------------------------------------------------------


def int_div(a: int, b: int) -> int:
    q = abs(a) // abs(b)
    return q if (a < 0) == (b < 0) else -q


def int_mod(a: int, b: int) -> int:
    r = abs(a) % abs(b)
    return -r if a < 0 else r


def int_lsr(a: int, n: int) -> int:
    return (a & 0x7FFFFFFFFFFFFFFF) >> n if a < 0 else a >> n


def compare_int(a: int, b: int) -> int:
    return -1 if a < b else 1 if a > b else 0


def compare_bool(a: bool, b: bool) -> int:
    return (1 if a else 0) - (1 if b else 0)


def compare_bytes(a: bytes, b: bytes) -> int:
    return -1 if a < b else 1 if a > b else 0


def _of_string(s: bytes, bits: int) -> Some[int] | None:
    """A decimal number of that many bits; or 0x, 0o, 0b and the bits, as OCaml reads them"""
    neg = s[:1] == b"-"
    t = s[1:] if neg or s[:1] == b"+" else s
    base = 10
    prefix = t[:2].lower()
    if prefix == b"0x":
        base = 16
    elif prefix == b"0o":
        base = 8
    elif prefix == b"0b":
        base = 2
    elif prefix == b"0u":
        base = 11
    if base != 10:
        t = t[2:]
    limit = 1 << (bits - 1) if base == 10 else 1 << bits
    base = 10 if base == 11 else base
    if len(t) == 0 or t[0] == 95:
        return None
    n = 0
    for c in t:
        if c == 95:
            continue
        d = c - 48 if 48 <= c <= 57 else (c | 32) - 87 if 97 <= (c | 32) <= 122 else 99
        if d >= base:
            return None
        n = n * base + d
        if n > limit:
            return None
    if base == 10 and limit == 1 << (bits - 1):
        if n == limit and not neg:
            return None
        return Some(-n if neg else n)
    if n >= limit:
        return None
    if neg:
        n = -n
    n &= (1 << bits) - 1
    return Some(n - (1 << bits) if n >> (bits - 1) else n)


def int_of_string_opt(s: bytes) -> Some[int] | None:
    return _of_string(s, 63)


def int64_of_string_opt(s: bytes) -> Some[int] | None:
    return _of_string(s, 64)


def int_of_string(s: bytes) -> int:
    r = _of_string(s, 63)
    if r is None:
        raise Failure(b"int_of_string")
    return r.v


def string_of_int(n: int) -> bytes:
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


def string_concat(sep: bytes, l: Cons[bytes] | Nil) -> bytes:
    b = bytearray()
    first = True
    while isinstance(l, Cons):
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


def string_split_on_char(c: int, s: bytes) -> Cons[bytes] | Nil:
    r: Cons[bytes] | Nil = NIL
    for part in reversed(s.split(bytes([c]))):
        r = Cons(part, r)
    return r


def string_iteri(s: bytes, f: Callable[[int, int], None]) -> None:
    i = 0
    for c in s:
        f(i, c)
        i += 1


def string_map(s: bytes, f: Callable[[int], int]) -> bytes:
    b = bytearray()
    for c in s:
        b.append(f(c))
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


def option_to_list[A](o: Some[A] | None) -> Cons[A] | Nil:
    return Cons(o.v, NIL) if o is not None else NIL


def option_is_some(o: Some[Any] | None) -> bool:
    return o is not None


def option_is_none(o: Some[Any] | None) -> bool:
    return o is None


# -- lists ---------------------------------------------------------------------


def of_array[A](a: list[A]) -> Cons[A] | Nil:
    r: Cons[A] | Nil = NIL
    for x in reversed(a):
        r = Cons(x, r)
    return r


def list_rev[T](l: Cons[T] | Nil) -> Cons[T] | Nil:
    r: Cons[T] | Nil = NIL
    while isinstance(l, Cons):
        r = Cons(l.head, r)
        l = l.tail
    return r


def list_rev_append[T](l: Cons[T] | Nil, r: Cons[T] | Nil) -> Cons[T] | Nil:
    while isinstance(l, Cons):
        r = Cons(l.head, r)
        l = l.tail
    return r


def append[T](a: Cons[T] | Nil, b: Cons[T] | Nil) -> Cons[T] | Nil:
    """a @ b"""
    if isinstance(b, Nil):
        return a
    return list_rev_append(list_rev(a), b)


def list_length[A](l: Cons[A] | Nil) -> int:
    n = 0
    while isinstance(l, Cons):
        n += 1
        l = l.tail
    return n


def list_hd[A](l: Cons[A] | Nil) -> A:
    if isinstance(l, Cons):
        return l.head
    raise Failure(b"hd")


def list_tl[A](l: Cons[A] | Nil) -> Cons[A] | Nil:
    if isinstance(l, Cons):
        return l.tail
    raise Failure(b"tl")


def list_nth[A](l: Cons[A] | Nil, n: int) -> A:
    if n < 0:
        raise InvalidArgument(b"List.nth")
    while isinstance(l, Cons):
        if n == 0:
            return l.head
        n -= 1
        l = l.tail
    raise Failure(b"nth")


def list_nth_opt[A](l: Cons[A] | Nil, n: int) -> Some[A] | None:
    if n < 0:
        raise InvalidArgument(b"List.nth")
    while isinstance(l, Cons):
        if n == 0:
            return Some(l.head)
        n -= 1
        l = l.tail
    return None


def list_init[A](n: int, f: Callable[[int], A]) -> Cons[A] | Nil:
    r: Cons[A] | Nil = NIL
    for i in range(n):
        r = Cons(f(i), r)
    return list_rev(r)


def list_map[A, B](l: Cons[A] | Nil, f: Callable[[A], B]) -> Cons[B] | Nil:
    r: Cons[B] | Nil = NIL
    while isinstance(l, Cons):
        r = Cons(f(l.head), r)
        l = l.tail
    return list_rev(r)


def list_rev_map[A, B](l: Cons[A] | Nil, f: Callable[[A], B]) -> Cons[B] | Nil:
    r: Cons[B] | Nil = NIL
    while isinstance(l, Cons):
        r = Cons(f(l.head), r)
        l = l.tail
    return r


def list_mapi[A, B](l: Cons[A] | Nil, f: Callable[[int, A], B]) -> Cons[B] | Nil:
    r: Cons[B] | Nil = NIL
    i = 0
    while isinstance(l, Cons):
        r = Cons(f(i, l.head), r)
        i += 1
        l = l.tail
    return list_rev(r)


def list_map2[A, B, C](l: Cons[A] | Nil, m: Cons[B] | Nil, f: Callable[[A, B], C]) -> Cons[C] | Nil:
    r: Cons[C] | Nil = NIL
    while isinstance(l, Cons) and isinstance(m, Cons):
        r = Cons(f(l.head, m.head), r)
        l = l.tail
        m = m.tail
    if isinstance(l, Cons) or isinstance(m, Cons):
        raise InvalidArgument(b"List.map2")
    return list_rev(r)


def list_iter[A](l: Cons[A] | Nil, f: Callable[[A], None]) -> None:
    while isinstance(l, Cons):
        f(l.head)
        l = l.tail


def list_iteri[A](l: Cons[A] | Nil, f: Callable[[int, A], None]) -> None:
    i = 0
    while isinstance(l, Cons):
        f(i, l.head)
        i += 1
        l = l.tail


def list_iter2[A, B](l: Cons[A] | Nil, m: Cons[B] | Nil, f: Callable[[A, B], None]) -> None:
    while isinstance(l, Cons) and isinstance(m, Cons):
        f(l.head, m.head)
        l = l.tail
        m = m.tail
    if isinstance(l, Cons) or isinstance(m, Cons):
        raise InvalidArgument(b"List.iter2")


def list_fold_left[A, B](a: A, l: Cons[B] | Nil, f: Callable[[A, B], A]) -> A:
    while isinstance(l, Cons):
        a = f(a, l.head)
        l = l.tail
    return a


def list_fold_right[A, B](l: Cons[A] | Nil, b: B, f: Callable[[A, B], B]) -> B:
    m = list_rev(l)
    while isinstance(m, Cons):
        b = f(m.head, b)
        m = m.tail
    return b


def list_exists[A](l: Cons[A] | Nil, f: Callable[[A], bool]) -> bool:
    while isinstance(l, Cons):
        if f(l.head):
            return True
        l = l.tail
    return False


def list_for_all[A](l: Cons[A] | Nil, f: Callable[[A], bool]) -> bool:
    while isinstance(l, Cons):
        if not f(l.head):
            return False
        l = l.tail
    return True


def list_for_all2[A, B](l: Cons[A] | Nil, m: Cons[B] | Nil, f: Callable[[A, B], bool]) -> bool:
    while isinstance(l, Cons) and isinstance(m, Cons):
        if not f(l.head, m.head):
            return False
        l = l.tail
        m = m.tail
    if isinstance(l, Cons) or isinstance(m, Cons):
        raise InvalidArgument(b"List.for_all2")
    return True


def list_find_opt[A](l: Cons[A] | Nil, f: Callable[[A], bool]) -> Some[A] | None:
    while isinstance(l, Cons):
        if f(l.head):
            return Some(l.head)
        l = l.tail
    return None


def list_find[A](l: Cons[A] | Nil, f: Callable[[A], bool]) -> A:
    while isinstance(l, Cons):
        if f(l.head):
            return l.head
        l = l.tail
    raise NotFound()


def list_find_index[A](l: Cons[A] | Nil, f: Callable[[A], bool]) -> Some[int] | None:
    i = 0
    while isinstance(l, Cons):
        if f(l.head):
            return Some(i)
        i += 1
        l = l.tail
    return None


def list_find_map[A, B](l: Cons[A] | Nil, f: Callable[[A], Some[B] | None]) -> Some[B] | None:
    while isinstance(l, Cons):
        r = f(l.head)
        if r is not None:
            return r
        l = l.tail
    return None


def list_filter[A](l: Cons[A] | Nil, f: Callable[[A], bool]) -> Cons[A] | Nil:
    r: Cons[A] | Nil = NIL
    while isinstance(l, Cons):
        if f(l.head):
            r = Cons(l.head, r)
        l = l.tail
    return list_rev(r)


def list_filteri[A](l: Cons[A] | Nil, f: Callable[[int, A], bool]) -> Cons[A] | Nil:
    r: Cons[A] | Nil = NIL
    i = 0
    while isinstance(l, Cons):
        if f(i, l.head):
            r = Cons(l.head, r)
        i += 1
        l = l.tail
    return list_rev(r)


def list_filter_map[A, B](l: Cons[A] | Nil, f: Callable[[A], Some[B] | None]) -> Cons[B] | Nil:
    r: Cons[B] | Nil = NIL
    while isinstance(l, Cons):
        x = f(l.head)
        if x is not None:
            r = Cons(x.v, r)
        l = l.tail
    return list_rev(r)


def list_concat_map[A, B](l: Cons[A] | Nil, f: Callable[[A], Cons[B] | Nil]) -> Cons[B] | Nil:
    r: Cons[B] | Nil = NIL
    while isinstance(l, Cons):
        r = list_rev_append(f(l.head), r)
        l = l.tail
    return list_rev(r)


def list_concat[A](l: Cons[Cons[A] | Nil] | Nil) -> Cons[A] | Nil:
    r: Cons[A] | Nil = NIL
    while isinstance(l, Cons):
        r = list_rev_append(l.head, r)
        l = l.tail
    return list_rev(r)


def list_partition[A](l: Cons[A] | Nil, f: Callable[[A], bool]) -> tuple[Cons[A] | Nil, Cons[A] | Nil]:
    yes: Cons[A] | Nil = NIL
    no: Cons[A] | Nil = NIL
    while isinstance(l, Cons):
        if f(l.head):
            yes = Cons(l.head, yes)
        else:
            no = Cons(l.head, no)
        l = l.tail
    return (list_rev(yes), list_rev(no))


def list_combine[A, B](l: Cons[A] | Nil, m: Cons[B] | Nil) -> Cons[tuple[A, B]] | Nil:
    r: Cons[tuple[A, B]] | Nil = NIL
    while isinstance(l, Cons) and isinstance(m, Cons):
        r = Cons((l.head, m.head), r)
        l = l.tail
        m = m.tail
    if isinstance(l, Cons) or isinstance(m, Cons):
        raise InvalidArgument(b"List.combine")
    return list_rev(r)


def list_split[A, B](l: Cons[tuple[A, B]] | Nil) -> tuple[Cons[A] | Nil, Cons[B] | Nil]:
    a: Cons[A] | Nil = NIL
    b: Cons[B] | Nil = NIL
    while isinstance(l, Cons):
        x, y = l.head
        a = Cons(x, a)
        b = Cons(y, b)
        l = l.tail
    return (list_rev(a), list_rev(b))


def list_assoc_opt[A, B](l: Cons[tuple[A, B]] | Nil, is_key: Callable[[A], bool]) -> Some[B] | None:
    while isinstance(l, Cons):
        a, b = l.head
        if is_key(a):
            return Some(b)
        l = l.tail
    return None


def list_assoc[A, B](l: Cons[tuple[A, B]] | Nil, is_key: Callable[[A], bool]) -> B:
    while isinstance(l, Cons):
        a, b = l.head
        if is_key(a):
            return b
        l = l.tail
    raise NotFound()


def list_mem_assoc[A, B](l: Cons[tuple[A, B]] | Nil, is_key: Callable[[A], bool]) -> bool:
    while isinstance(l, Cons):
        if is_key(l.head[0]):
            return True
        l = l.tail
    return False


def _sorted[A](a: list[A], compare: Callable[[A, A], int]) -> list[A]:
    """A merge sort, as OCaml's: equal ones keep their order"""
    n = len(a)
    if n <= 1:
        return a
    x = _sorted(a[: n // 2], compare)
    y = _sorted(a[n // 2 :], compare)
    r: list[A] = []
    i = 0
    j = 0
    while i < len(x) and j < len(y):
        if compare(x[i], y[j]) <= 0:
            r.append(x[i])
            i += 1
        else:
            r.append(y[j])
            j += 1
    r.extend(x[i:])
    r.extend(y[j:])
    return r


def list_sort[A](l: Cons[A] | Nil, compare: Callable[[A, A], int]) -> Cons[A] | Nil:
    return of_array(_sorted(array_of_list(l), compare))


def list_stable_sort[A](l: Cons[A] | Nil, compare: Callable[[A, A], int]) -> Cons[A] | Nil:
    return list_sort(l, compare)


def list_sort_uniq[A](l: Cons[A] | Nil, compare: Callable[[A, A], int]) -> Cons[A] | Nil:
    r: Cons[A] | Nil = NIL
    for x in reversed(_sorted(array_of_list(l), compare)):
        if isinstance(r, Cons) and compare(x, r.head) == 0:
            r = r.tail
        r = Cons(x, r)
    return r


# -- arrays --------------------------------------------------------------------


def array_of_list[A](l: Cons[A] | Nil) -> list[A]:
    r: list[A] = []
    while isinstance(l, Cons):
        r.append(l.head)
        l = l.tail
    return r


def array_to_list[A](a: list[A]) -> Cons[A] | Nil:
    return of_array(a)


def array_sub[A](a: list[A], start: int, n: int) -> list[A]:
    if start < 0 or n < 0 or start + n > len(a):
        raise InvalidArgument(b"Array.sub")
    return a[start : start + n]


def array_append[A](a: list[A], b: list[A]) -> list[A]:
    return a + b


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
class Hashtbl[K, V]:
    """OCaml 5.3's table: count bindings, the bucket array, and the size it started at. A binding is (key, its hash,
    its text, value): the hash places it, the text (bytes, which a key of any type is written as) says whether a key
    is the one looked for, and the key itself is what iteration gives back."""

    count: int
    buckets: list[list[tuple[K, int, bytes, V]]]
    initial_size: int


def _power_2_above(x: int, n: int) -> int:
    if x >= n:
        return x
    if x * 2 > 0x3FFFFFFFFFFFFFFF:
        return x
    return _power_2_above(x * 2, n)


def hashtbl_size(n: int) -> int:
    """Hashtbl.create n: the bucket array has power_2_above 16 n entries"""
    return _power_2_above(16, n)


def _hashtbl_bucket[K, V](t: Hashtbl[K, V], h: int) -> list[tuple[K, int, bytes, V]]:
    return t.buckets[h & (len(t.buckets) - 1)]


def _hashtbl_index[K, V](b: list[tuple[K, int, bytes, V]], kt: bytes) -> int:
    for i in range(len(b)):
        if b[i][2] == kt:
            return i
    return -1


def _hashtbl_resize[K, V](t: Hashtbl[K, V]) -> None:
    """OCaml's resize: twice the buckets, the old chains appended in order, so newest first stays"""
    nsize = len(t.buckets) * 2
    if nsize >= 0x3FFFFFFFFFFFFFFF:
        return
    ndata: list[list[tuple[K, int, bytes, V]]] = []
    for _ in range(nsize):
        ndata.append([])
    for b in t.buckets:
        for entry in b:
            ndata[entry[1] & (nsize - 1)].append(entry)
    t.buckets = ndata


def hashtbl_add[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes, v: V) -> None:
    _hashtbl_bucket(t, h).insert(0, (k, h, kt, v))
    t.count += 1
    if t.count > len(t.buckets) * 2:
        _hashtbl_resize(t)


def hashtbl_replace[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes, v: V) -> None:
    b = _hashtbl_bucket(t, h)
    i = _hashtbl_index(b, kt)
    if i >= 0:
        b[i] = (k, h, kt, v)
    else:
        b.insert(0, (k, h, kt, v))
        t.count += 1
        if t.count > len(t.buckets) * 2:
            _hashtbl_resize(t)


def hashtbl_remove[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> None:
    b = _hashtbl_bucket(t, h)
    i = _hashtbl_index(b, kt)
    if i >= 0:
        del b[i]
        t.count -= 1


def hashtbl_mem[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> bool:
    return _hashtbl_index(_hashtbl_bucket(t, h), kt) >= 0


def hashtbl_find[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> V:
    b = _hashtbl_bucket(t, h)
    i = _hashtbl_index(b, kt)
    if i < 0:
        raise NotFound()
    return b[i][3]


def hashtbl_find_opt[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> Some[V] | None:
    b = _hashtbl_bucket(t, h)
    i = _hashtbl_index(b, kt)
    return Some(b[i][3]) if i >= 0 else None


def hashtbl_find_all[K, V](t: Hashtbl[K, V], k: K, h: int, kt: bytes) -> Cons[V] | Nil:
    out: list[V] = []
    for entry in _hashtbl_bucket(t, h):
        if entry[2] == kt:
            out.append(entry[3])
    return of_array(out)


def hashtbl_length[K, V](t: Hashtbl[K, V]) -> int:
    return t.count


def hashtbl_clear[K, V](t: Hashtbl[K, V]) -> None:
    """OCaml's clear: the same bucket array, emptied"""
    if t.count > 0:
        t.count = 0
        for b in t.buckets:
            b.clear()


def hashtbl_reset[K, V](t: Hashtbl[K, V]) -> None:
    """OCaml's reset: back to a bucket array of initial_size entries"""
    t.count = 0
    if len(t.buckets) == t.initial_size:
        for b in t.buckets:
            b.clear()
    else:
        t.buckets = []
        for _ in range(t.initial_size):
            t.buckets.append([])


def hashtbl_copy[K, V](t: Hashtbl[K, V]) -> Hashtbl[K, V]:
    return Hashtbl[K, V](t.count, [list(b) for b in t.buckets], t.initial_size)


def hashtbl_iter[K, V](t: Hashtbl[K, V], f: Callable[[K, V], None]) -> None:
    d = t.buckets
    i = 0
    while i < len(d):
        b = list(d[i])
        i += 1
        for k, _, _, v in b:
            f(k, v)


def hashtbl_fold[K, V, A](t: Hashtbl[K, V], a: A, f: Callable[[K, V, A], A]) -> A:
    d = t.buckets
    i = 0
    while i < len(d):
        b = list(d[i])
        i += 1
        for k, _, _, v in b:
            a = f(k, v, a)
    return a


def hashtbl_filter_map_inplace[K, V](t: Hashtbl[K, V], f: Callable[[K, V], Some[V] | None]) -> None:
    d = t.buckets
    i = 0
    while i < len(d):
        out: list[tuple[K, int, bytes, V]] = []
        for k, h, kt, v in list(d[i]):
            r = f(k, v)
            if isinstance(r, Some):
                out.append((k, h, kt, r.v))
            else:
                t.count -= 1
        d[i] = out
        i += 1


def hashtbl_to_seq_keys[K, V](t: Hashtbl[K, V]) -> Cons[K] | Nil:
    out: list[K] = []
    for b in t.buckets:
        for entry in b:
            out.append(entry[0])
    return of_array(out)


def hashtbl_to_seq[K, V](t: Hashtbl[K, V]) -> Cons[tuple[K, V]] | Nil:
    out: list[tuple[K, V]] = []
    for b in t.buckets:
        for k, _, _, v in b:
            out.append((k, v))
    return of_array(out)


# -- Set.Make, Map.Make and Hashtbl.Make ----------------------------------------
#
# A set and a map are sorted Python lists, ordered by the comparison their element or key type gives; a functor's
# hash table keeps the hash and the equality its argument module gave. Iteration of a table is in the order its
# buckets were first made, which is not OCaml's order (README.md).


def _sequence[A](l: Cons[A] | Nil) -> list[A]:
    out: list[A] = []
    while isinstance(l, Cons):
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


def set_add[A](x: A, s: list[A], cmp: Callable[[A, A], int]) -> list[A]:
    i, found = _set_index(s, x, cmp)
    return s if found else s[:i] + [x] + s[i:]


def set_remove[A](x: A, s: list[A], cmp: Callable[[A, A], int]) -> list[A]:
    i, found = _set_index(s, x, cmp)
    return s[:i] + s[i + 1:] if found else s


def set_mem[A](x: A, s: list[A], cmp: Callable[[A, A], int]) -> bool:
    return _set_index(s, x, cmp)[1]


def set_is_empty[A](s: list[A]) -> bool:
    return len(s) == 0


def set_cardinal[A](s: list[A]) -> int:
    return len(s)


def set_of_list[A](l: Cons[A] | Nil, cmp: Callable[[A, A], int]) -> list[A]:
    a = _sorted(_sequence(l), cmp)
    out = []
    for x in a:
        if not out or cmp(out[-1], x) != 0:
            out.append(x)
    return out


def set_elements[A](s: list[A]) -> Cons[A] | Nil:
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


def set_concat[A](ll: Cons[Cons[A] | Nil] | Nil, cmp: Callable[[A, A], int]) -> list[A]:
    a: list[A] = []
    for s in _sequence(ll):
        a.extend(s)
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
    return m[:i] + [(k, v)] + m[i + 1:] if found else m[:i] + [(k, v)] + m[i:]


def map_remove[K, V](k: K, m: list[tuple[K, V]], cmp: Callable[[K, K], int]) -> list[tuple[K, V]]:
    i, found = _map_index(m, k, cmp)
    return m[:i] + m[i + 1:] if found else m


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


def map_bindings[K, V](m: list[tuple[K, V]]) -> Cons[tuple[K, V]] | Nil:
    return of_array(list(m))


def map_to_list[K, V](m: list[tuple[K, V]]) -> Cons[tuple[K, V]] | Nil:
    return of_array(list(m))


def map_keys[K, V](m: list[tuple[K, V]]) -> Cons[K] | Nil:
    return of_array([k for k, _ in m])


def map_values[K, V](m: list[tuple[K, V]]) -> Cons[V] | Nil:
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


def map_of_list[K, V](l: Cons[tuple[K, V]] | Nil, cmp: Callable[[K, K], int]) -> list[tuple[K, V]]:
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
    out: list[tuple[K, V3]] = []
    i = j = 0
    while i < len(m1) and j < len(m2):
        c = cmp(m1[i][0], m2[j][0])
        if c < 0:
            k = m1[i][0]
            r = f(k, Some(m1[i][1]), None)
            i += 1
        elif c > 0:
            k = m2[j][0]
            r = f(k, None, Some(m2[j][1]))
            j += 1
        else:
            k = m1[i][0]
            r = f(k, Some(m1[i][1]), Some(m2[j][1]))
            i += 1
            j += 1
        if isinstance(r, Some):
            out.append((k, r.v))
    while i < len(m1):
        r = f(m1[i][0], Some(m1[i][1]), None)
        if isinstance(r, Some):
            out.append((m1[i][0], r.v))
        i += 1
    while j < len(m2):
        r = f(m2[j][0], None, Some(m2[j][1]))
        if isinstance(r, Some):
            out.append((m2[j][0], r.v))
        j += 1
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


class Ht[K, V]:
    """A hash table of Hashtbl.Make: the hash and the equality its argument module gave"""

    __slots__ = ("hash", "equal", "buckets", "count")

    def __init__(self, hash: Callable[[K], int], equal: Callable[[K, K], bool]) -> None:
        self.hash = hash
        self.equal = equal
        self.buckets: dict[int, list[tuple[K, V]]] = {}
        self.count = 0


def _ht_bucket[K, V](t: Ht[K, V], k: K) -> list[tuple[K, V]]:
    h = t.hash(k)
    b = t.buckets.get(h)
    if b is None:
        b = []
        t.buckets[h] = b
    return b


def _ht_index[K, V](b: list[tuple[K, V]], k: K, equal: Callable[[K, K], bool]) -> int:
    for i in range(len(b)):
        if equal(b[i][0], k):
            return i
    return -1


def ht_add[K, V](t: Ht[K, V], k: K, v: V) -> None:
    b = _ht_bucket(t, k)
    if _ht_index(b, k, t.equal) < 0:
        b.append((k, v))
        t.count += 1


def ht_replace[K, V](t: Ht[K, V], k: K, v: V) -> None:
    b = _ht_bucket(t, k)
    i = _ht_index(b, k, t.equal)
    if i < 0:
        b.append((k, v))
        t.count += 1
    else:
        b[i] = (k, v)


def ht_remove[K, V](t: Ht[K, V], k: K) -> None:
    b = _ht_bucket(t, k)
    i = _ht_index(b, k, t.equal)
    if i >= 0:
        del b[i]
        t.count -= 1


def ht_mem[K, V](t: Ht[K, V], k: K) -> bool:
    return _ht_index(_ht_bucket(t, k), k, t.equal) >= 0


def ht_find[K, V](t: Ht[K, V], k: K) -> V:
    b = _ht_bucket(t, k)
    i = _ht_index(b, k, t.equal)
    if i < 0:
        raise NotFound()
    return b[i][1]


def ht_find_opt[K, V](t: Ht[K, V], k: K) -> Some[V] | None:
    b = _ht_bucket(t, k)
    i = _ht_index(b, k, t.equal)
    return Some(b[i][1]) if i >= 0 else None


def ht_length[K, V](t: Ht[K, V]) -> int:
    return t.count


def ht_clear[K, V](t: Ht[K, V]) -> None:
    t.buckets.clear()
    t.count = 0


def ht_reset[K, V](t: Ht[K, V]) -> None:
    t.buckets.clear()
    t.count = 0


def ht_copy[K, V](t: Ht[K, V]) -> Ht[K, V]:
    r: Ht[K, V] = Ht[K, V](t.hash, t.equal)
    r.buckets = { h: list(b) for h, b in t.buckets.items() }
    r.count = t.count
    return r


def ht_iter[K, V](t: Ht[K, V], f: Callable[[K, V], None]) -> None:
    for b in t.buckets.values():
        for k, v in b:
            f(k, v)


def ht_fold[K, V, A](t: Ht[K, V], a: A, f: Callable[[K, V, A], A]) -> A:
    for b in t.buckets.values():
        for k, v in b:
            a = f(k, v, a)
    return a


def ht_replace_seq[K, V](t: Ht[K, V], seq: Cons[tuple[K, V]] | Nil) -> None:
    while isinstance(seq, Cons):
        k, v = seq.head
        ht_replace(t, k, v)
        seq = seq.tail


def ht_add_seq[K, V](t: Ht[K, V], seq: Cons[tuple[K, V]] | Nil) -> None:
    while isinstance(seq, Cons):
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


def _hash_any(x, depth: int, seen: set) -> int:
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


def hash_any(x) -> int:
    return _hash_any(x, 10, set())


# -- suspensions ---------------------------------------------------------------


@dataclass(slots=True)
class Lazy[T]:
    f: Callable[[], T]
    v: Some[T] | None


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
    n &= 0xFFFFFFFFFFFFFFFF
    return n - 0x10000000000000000 if n >> 63 else n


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
    return int64_wrap((a & 0xFFFFFFFFFFFFFFFF) >> n)


def int64_logxor(a: int, b: int) -> int:
    return a ^ b


def int64_lognot(a: int) -> int:
    return ~a


def int64_shift_left(a: int, n: int) -> int:
    return int64_wrap(a << n)


def int64_shift_right(a: int, n: int) -> int:
    return a >> n


def int64_rem(a: int, b: int) -> int:
    return int_mod(a, b)


def int64_div(a: int, b: int) -> int:
    return int64_wrap(int_div(a, b))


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
    return format(n if n >= 0 else n + (1 << 63), _format_spec(flags, "x")).encode()


def format_g(flags: str, x: float) -> bytes:
    return format(x, _format_spec(flags, "g")).encode()


def format_f(flags: str, x: float) -> bytes:
    return format(x, _format_spec(flags, "f")).encode()


def format_e(flags: str, x: float) -> bytes:
    return format(x, _format_spec(flags, "e")).encode()


def format_s(flags: str, s: bytes) -> bytes:
    n = int(flags.replace("-", ""))
    pad = b" " * (n - len(s))
    return s + pad if "-" in flags else pad + s


def prerr_endline(s: bytes) -> None:
    print(s.decode("utf-8", "surrogateescape"), file=sys.stderr)


def print_endline(s: bytes) -> None:
    print(s.decode("utf-8", "surrogateescape"))


def read_file(path: bytes) -> bytes:
    try:
        with open(path.decode("utf-8", "surrogateescape"), "rb") as f:
            return f.read()
    except OSError as e:
        raise SysError(path) from e


def string_fold_left[A](a: A, s: bytes, f: Callable[[A, int], A]) -> A:
    for c in s:
        a = f(a, c)
    return a


def ldexp(x: float, n: int) -> float:
    return math.ldexp(x, n)


def power(x: float, y: float) -> float:
    return math.pow(x, y)


def int64_to_int32(n: int) -> int:
    n &= 0xFFFFFFFF
    return n - 0x100000000 if n >> 31 else n


def format_h(flags: str, x: float) -> bytes:
    """C's %h"""
    sign = b"-" if math.copysign(1.0, x) < 0.0 else b""
    x = abs(x)
    if math.isnan(x):
        return b"nan"
    if math.isinf(x):
        return sign + b"infinity"
    if x == 0.0:
        return sign + b"0x0p+0"
    m, e = math.frexp(x)
    e -= 1
    bits = int((m * 2.0 - 1.0) * 4503599627370496.0)
    digits = format(bits, "013x").rstrip("0")
    tail = "." + digits if digits != "" else ""
    return sign + f"0x1{tail}p{'+' if e >= 0 else '-'}{abs(e)}".encode()


def char_quoted(c: int) -> bytes:
    if c == 39:
        return b"'\\''"
    return b"'" + (b'"' if c == 34 else string_escaped(bytes([c]))) + b"'"


def float_is_integer(x: float) -> bool:
    return float_floor(x) == x and not math.isinf(x)


def uchar_utf_decode_is_valid(d: UtfDecode) -> bool:
    return d.valid


def uchar_utf_decode_uchar(d: UtfDecode) -> int:
    return d.uchar


def array_mapi[A, B](a: list[A], f: Callable[[int, A], B]) -> list[B]:
    return [f(i, a[i]) for i in range(len(a))]


def int64_of_float(x: float) -> int:
    return int64_wrap(int(x))


def float_of_string(s: bytes) -> float:
    return float(s.decode())


def float_of_string_opt(s: bytes) -> Some[float] | None:
    try:
        return Some(float(s.decode()))
    except ValueError:
        return None


# -- Hashtbl.hash: OCaml's MurmurHash3 -----------------------------------------


def _hash_mix(h: int, d: int) -> int:
    d = d * 0xCC9E2D51 & 0xFFFFFFFF
    d = (d << 15 | d >> 17) & 0xFFFFFFFF
    d = d * 0x1B873593 & 0xFFFFFFFF
    h ^= d
    h = (h << 13 | h >> 19) & 0xFFFFFFFF
    return h * 5 + 0xE6546B64 & 0xFFFFFFFF


def _hash_final(h: int) -> int:
    h ^= h >> 16
    h = h * 0x85EBCA6B & 0xFFFFFFFF
    h ^= h >> 13
    h = h * 0xC2B2AE35 & 0xFFFFFFFF
    h ^= h >> 16
    return h & 0x3FFFFFFF


def hash_int(n: int) -> int:
    n = 2 * n + 1
    return _hash_final(_hash_mix(0, (n >> 32 ^ n >> 63 ^ n) & 0xFFFFFFFF))


def hash_bytes(s: bytes) -> int:
    n = len(s)
    h = 0
    i = 0
    while i + 4 <= n:
        h = _hash_mix(h, s[i] | s[i + 1] << 8 | s[i + 2] << 16 | s[i + 3] << 24)
        i += 4
    if n & 3 != 0:
        w = 0
        for k in range(n & 3):
            w |= s[i + k] << 8 * k
        h = _hash_mix(h, w)
    return _hash_final(h ^ n & 0xFFFFFFFF)


def _hash_mix_intnat(h: int, d: int) -> int:
    """caml_hash_mix_intnat: the immediate ([d] is the tagged value, as the runtime gives it)"""
    n = (d >> 32) ^ (d >> 63) ^ d
    return _hash_mix(h, n & 0xFFFFFFFF)


def _hash_mix_string(h: int, s: bytes) -> int:
    """caml_hash_mix_string: 32-bit little-endian blocks, then the rest, then the length"""
    n = len(s)
    i = 0
    while i + 4 <= n:
        h = _hash_mix(h, s[i] | s[i + 1] << 8 | s[i + 2] << 16 | s[i + 3] << 24)
        i += 4
    if n & 3 != 0:
        w = 0
        for k in range(n & 3):
            w |= s[i + k] << 8 * k
        h = _hash_mix(h, w)
    return h ^ n & 0xFFFFFFFF


def _hash_mix_double(h: int, x: float) -> int:
    """caml_hash_mix_double: the two 32-bit halves, low first; every NaN and -0.0 made one"""
    bits = struct.unpack("<Q", struct.pack("<d", x))[0]
    lo = bits & 0xFFFFFFFF
    hi = bits >> 32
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
    return _hash_final(_hash_mix_string(0, bytes(x)))


def float_rem(x: float, y: float) -> float:
    return math.fmod(x, y)


def float_copy_sign(x: float, y: float) -> float:
    return math.copysign(x, y)


def float_floor(x: float) -> float:
    return math.copysign(float(math.floor(x)), x) if abs(x) < 4503599627370496.0 else x


def float_pow(x: float, y: float) -> float:
    return math.pow(x, y)


def int64_pred(n: int) -> int:
    return int64_wrap(n - 1)


def int64_succ(n: int) -> int:
    return int64_wrap(n + 1)


def list_to_seq[A](l: Cons[A] | Nil) -> Cons[A] | Nil:
    return l


def string_of_seq(l: Cons[int] | Nil) -> bytes:
    b = bytearray()
    while isinstance(l, Cons):
        b.append(l.head)
        l = l.tail
    return bytes(b)


def list_of_seq[A](l: Cons[A] | Nil) -> Cons[A] | Nil:
    return l


def string_to_seq(s: bytes) -> Cons[int] | Nil:
    r: Cons[int] | Nil = NIL
    for c in reversed(s):
        r = Cons(c, r)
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


def list_compare_lengths[A, B](a: Cons[A] | Nil, b: Cons[B] | Nil) -> int:
    while isinstance(a, Cons) and isinstance(b, Cons):
        a = a.tail
        b = b.tail
    return 1 if isinstance(a, Cons) else -1 if isinstance(b, Cons) else 0


def list_compare_length_with[A](a: Cons[A] | Nil, n: int) -> int:
    while isinstance(a, Cons):
        if n <= 0:
            return 1
        a = a.tail
        n -= 1
    return 0 if n == 0 else -1 if n > 0 else 1


def list_exists2[A, B](a: Cons[A] | Nil, b: Cons[B] | Nil, f: Callable[[A, B], bool]) -> bool:
    while isinstance(a, Cons) and isinstance(b, Cons):
        if f(a.head, b.head):
            return True
        a = a.tail
        b = b.tail
    if isinstance(a, Cons) or isinstance(b, Cons):
        raise InvalidArgument(b"List.exists2")
    return False


def list_fold_right2[A, B, C](a: Cons[A] | Nil, b: Cons[B] | Nil, c: C, f: Callable[[A, B, C], C]) -> C:
    pairs: list[tuple[A, B]] = []
    while isinstance(a, Cons) and isinstance(b, Cons):
        pairs.append((a.head, b.head))
        a = a.tail
        b = b.tail
    if isinstance(a, Cons) or isinstance(b, Cons):
        raise InvalidArgument(b"List.fold_right2")
    r: C = c
    for x, y in reversed(pairs):
        r = f(x, y, r)
    return r


def list_partition_map[A, B, C](l: Cons[A] | Nil, f: Callable[[A], Left[B] | Right[C]]) -> tuple[Cons[B] | Nil, Cons[C] | Nil]:
    yes: Cons[B] | Nil = NIL
    no: Cons[C] | Nil = NIL
    while isinstance(l, Cons):
        r = f(l.head)
        if isinstance(r, Left):
            yes = Cons(r.v, yes)
        else:
            no = Cons(r.e, no)
        l = l.tail
    return (list_rev(yes), list_rev(no))


def list_remove_assoc[A, B](l: Cons[tuple[A, B]] | Nil, is_key: Callable[[A], bool]) -> Cons[tuple[A, B]] | Nil:
    r: Cons[tuple[A, B]] | Nil = NIL
    while isinstance(l, Cons):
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
    return math.ldexp(x, n)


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
    return name.endswith(suffix)


def int32_bits_of_float(x: float) -> int:
    return struct.unpack("<i", struct.pack("<f", x))[0]


def list_fold_left2[A, B, C](a: C, l: Cons[A] | Nil, m: Cons[B] | Nil, f: Callable[[C, A, B], C]) -> C:
    while isinstance(l, Cons) and isinstance(m, Cons):
        a = f(a, l.head, m.head)
        l = l.tail
        m = m.tail
    if isinstance(l, Cons) or isinstance(m, Cons):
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


def result_get_ok[A, E](r: Ok[A] | Error[E]) -> A:
    if isinstance(r, Ok):
        return r.v
    raise InvalidArgument(b"Result.get_ok")


def result_get_error[A, E](r: Ok[A] | Error[E]) -> E:
    if isinstance(r, Error):
        return r.e
    raise InvalidArgument(b"Result.get_error")


def sys_is_directory(path: bytes) -> bool:
    return os.path.isdir(path.decode("utf-8", "surrogateescape"))


def sys_executable_name() -> bytes:
    return os.path.realpath(sys.argv[0]).encode("utf-8", "surrogateescape")


def unix_gettimeofday() -> float:
    return time.time()


def write_file(path: bytes, data: bytes) -> None:
    try:
        with open(path.decode("utf-8", "surrogateescape"), "wb") as f:
            f.write(data)
    except OSError as e:
        raise SysError(path) from e


def eprintf_bytes(s: bytes) -> None:
    print(s.decode("utf-8", "surrogateescape"), end="", file=sys.stderr)


def sys_readdir(path: bytes) -> list[bytes]:
    return [name.encode("utf-8", "surrogateescape") for name in os.listdir(path.decode("utf-8", "surrogateescape"))]


def filename_chop_suffix(name: bytes, suffix: bytes) -> bytes:
    if not name.endswith(suffix):
        raise InvalidArgument(b"Filename.chop_suffix")
    return name[:len(name) - len(suffix)]


# -- channels: what the compiler's parse.ml uses of In_channel and Out_channel -


@dataclass(slots=True)
class In_channel:
    data: bytes
    pos: int


@dataclass(slots=True)
class Out_channel:
    path: bytes
    data: bytearray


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


def close_in(ic: In_channel) -> None:
    pass


def open_out_bin(path: bytes) -> Out_channel:
    return Out_channel(path, bytearray())


def output_string(oc: Out_channel, s: bytes) -> None:
    oc.data.extend(s)


def buffer_output_buffer(oc: Out_channel, b: bytearray) -> None:
    oc.data.extend(b)


def flush(oc: Out_channel) -> None:
    pass


def close_out(oc: Out_channel) -> None:
    write_file(oc.path, bytes(oc.data))


# -- lexing: the two fields of a lexbuf that Menhir's generated parser touches --


@dataclass(slots=True)
class Position:
    pos_fname: bytes
    pos_lnum: int
    pos_bol: int
    pos_cnum: int


@dataclass(slots=True)
class Lexbuf:
    lex_start_p: Position
    lex_curr_p: Position


def lexing_from_string(s: bytes) -> Lexbuf:
    """Lexing.from_string: no file name, first line, at the start of it"""
    return Lexbuf(Position(b"", 1, 0, 0), Position(b"", 1, 0, 0))


# -- Format: what parse.ml uses, and the common functions ----------------------


@dataclass(slots=True)
class Formatter:
    data: bytearray


def format_pp_print_string(f: Formatter, s: bytes) -> None:
    f.data.extend(s)


def format_pp_print_bytes(f: Formatter, s: bytes) -> None:
    f.data.extend(s)


def format_pp_print_int(f: Formatter, n: int) -> None:
    f.data.extend(string_of_int(n))


def format_pp_print_bool(f: Formatter, b: bool) -> None:
    f.data.extend(string_of_bool(b))


def format_pp_print_char(f: Formatter, c: int) -> None:
    f.data.append(c)


def format_pp_print_newline(f: Formatter) -> None:
    f.data.extend(b"\n")


def format_pp_print_endline(f: Formatter) -> None:
    f.data.extend(b"\n")


def format_pp_print_flush(f: Formatter) -> None:
    pass


def format_pp_print_space(f: Formatter) -> None:
    f.data.extend(b" ")


def format_pp_print_cut(f: Formatter) -> None:
    f.data.extend(b" ")


def format_pp_print_break(f: Formatter, n: int, k: int = 0) -> None:
    if n > 0:
        f.data.extend(b" ")


def format_pp_open_box(f: Formatter, n: int) -> None:
    pass


def format_pp_close_box(f: Formatter) -> None:
    pass


def format_pp_print_string_if_newline(f: Formatter, s: bytes, a: int, b: int) -> None:
    f.data.extend(s)


# -- printf: a format read at run time (Printf.sprintf with a format variable) --


def _printf_pad(data: bytes, width: int, minus: bool) -> bytes:
    if len(data) >= width:
        return data
    pad = b" " * (width - len(data))
    return data + pad if minus else pad + data


def _printf_int(conv: str, v: int, flags: str, width: int, prec: int) -> bytes:
    """%d %i %u %x %X %o, by C's rules: %u and the unsigned ones see the 63-bit pattern as unsigned"""
    if conv in ("d", "i"):
        neg = v < 0
        mag = -v if neg else v
    else:
        neg = False
        mag = v if v >= 0 else v + (1 << 63)
    if conv == "x":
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
    if conv == "h":
        return _printf_pad(format_h(flags, x), width, "-" in flags)
    spec = "<" if "-" in flags else ""
    if "+" in flags:
        spec += "+"
    elif " " in flags:
        spec += " "
    if "#" in flags:
        spec += "#"
    if "0" in flags and "-" not in flags:
        spec += "0"
    if width > 0:
        spec += str(width)
    if prec >= 0:
        spec += "." + str(prec)
    spec += conv
    return format(x, spec).encode()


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
                out.extend(_printf_int(conv, a, flags, width, prec))
            else:
                raise InvalidArgument(b"printf")
        elif conv == "f" or conv == "g" or conv == "e" or conv == "h":
            if isinstance(a, float):
                out.extend(_printf_float(conv, a, flags, width, prec))
            else:
                raise InvalidArgument(b"printf")
        else:
            raise InvalidArgument(b"printf")
    return bytes(out)


def printf_one(fmt: bytes, a: object) -> bytes:
    return printf_bytes(fmt, [a])


# -- OCaml's 63-bit int arithmetic ----------------------------------------------


def int_wrap(n: int) -> int:
    n &= (1 << 63) - 1
    return n - (1 << 63) if n >= (1 << 62) else n


def int_add(a: int, b: int) -> int:
    return int_wrap(a + b)


def int_sub(a: int, b: int) -> int:
    return int_wrap(a - b)


def int_mul(a: int, b: int) -> int:
    return int_wrap(a * b)


def int_lsl(a: int, n: int) -> int:
    return int_wrap(a << (n & 63))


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


def sys_remove(path: bytes) -> None:
    try:
        os.remove(path.decode("utf-8", "surrogateescape"))
    except OSError as e:
        raise SysError(path) from e
