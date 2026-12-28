# SPDX-License-Identifier: MIT
"""What the translated program uses of OCaml's library. A string is bytes, a character an int; functions come last
among the arguments."""

from __future__ import annotations

import math
import sys
from collections.abc import Callable
from dataclasses import dataclass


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


def option_is_some[A](o: Some[A] | None) -> bool:
    return o is not None


def option_is_none[A](o: Some[A] | None) -> bool:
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
