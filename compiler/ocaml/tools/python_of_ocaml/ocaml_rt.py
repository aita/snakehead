# SPDX-License-Identifier: MIT
"""What the translated program uses of OCaml's library. A string is bytes, a character an int; functions come last
among the arguments."""

from __future__ import annotations

import math
import sys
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


@dataclass(slots=True)
class Hashtbl[K, V]:
    """[older]: what [add] has hidden, the last first. Keys come in the order they were first added in, not in that of
    OCaml's buckets."""

    now: dict[K, V]
    older: dict[K, Cons[V] | Nil]


def hashtbl_add[K, V](t: Hashtbl[K, V], k: K, v: V) -> None:
    if k in t.now:
        before: Cons[V] | Nil = t.older[k] if k in t.older else NIL
        t.older[k] = Cons(t.now[k], before)
    t.now[k] = v


def hashtbl_replace[K, V](t: Hashtbl[K, V], k: K, v: V) -> None:
    t.now[k] = v


def hashtbl_remove[K, V](t: Hashtbl[K, V], k: K) -> None:
    if k in t.older:
        l = t.older[k]
        if isinstance(l, Cons):
            t.now[k] = l.head
            t.older[k] = l.tail
            return
    if k in t.now:
        del t.now[k]


def hashtbl_mem[K, V](t: Hashtbl[K, V], k: K) -> bool:
    return k in t.now


def hashtbl_find[K, V](t: Hashtbl[K, V], k: K) -> V:
    if k in t.now:
        return t.now[k]
    raise NotFound()


def hashtbl_find_opt[K, V](t: Hashtbl[K, V], k: K) -> Some[V] | None:
    return Some(t.now[k]) if k in t.now else None


def hashtbl_length[K, V](t: Hashtbl[K, V]) -> int:
    n = len(t.now)
    for l in t.older.values():
        n += list_length(l)
    return n


def hashtbl_reset[K, V](t: Hashtbl[K, V]) -> None:
    t.now.clear()
    t.older.clear()


def hashtbl_clear[K, V](t: Hashtbl[K, V]) -> None:
    hashtbl_reset(t)


def hashtbl_iter[K, V](t: Hashtbl[K, V], f: Callable[[K, V], None]) -> None:
    for k in list(t.now.keys()):
        f(k, t.now[k])


def hashtbl_fold[K, V, A](t: Hashtbl[K, V], a: A, f: Callable[[K, V, A], A]) -> A:
    for k in list(t.now.keys()):
        a = f(k, t.now[k], a)
    return a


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


def hashtbl_copy[K, V](t: Hashtbl[K, V]) -> Hashtbl[K, V]:
    return Hashtbl(t.now.copy(), t.older.copy())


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
