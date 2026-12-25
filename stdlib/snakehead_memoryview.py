# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""The built-in memoryview, of typed code: a module that names it imports it from here (Syntax.Implicit_import), and the
compiler writes v[i], v[a:b] and their assignments as calls of _item, _part, _put and _put_part.

A view of a bytes or a bytearray, format "B", one dimension. A view of a bytearray follows it, as PyPy's does: what it shows
is the bytearray's bytes as they are now, and fewer of them where the bytearray became shorter. CPython raises
BufferError when a bytearray is resized while a view of it lives (docs/design/span.md, section 3).

The messages are CPython 3.14's."""
from __future__ import annotations

from collections.abc import Iterator
from typing import final

from snakehead.pragma import cpp
from snakehead.types import i64

__all__ = ["memoryview"]

_RELEASED = "operation forbidden on released memoryview object"
_READ_ONLY = "cannot modify read-only memory"
_INDEX = "index out of bounds on dimension 1"
_LARGE = "cannot fit 'int' into an index-sized integer"
_NOT_FOUND = "memoryview.index(x): x not found"

_WHOLE = i64(1) << i64(46)  # (more bytes than any bytearray has: a view with this end grows with its bytearray)


# One byte of the part [start, stop) of `fixed` or, where `follows`, of `data`; -1 where the index is outside
@cpp("snakehead::views::item", raises=False, allocates=None)
def _byte(fixed: bytes, data: bytearray, follows: bool, start: i64, stop: i64, index: int, /) -> int: ...


# Stores a byte of 0 to 255; False where the index is outside
@cpp("snakehead::views::store", raises=False, allocates=None)
def _store(data: bytearray, start: i64, stop: i64, index: int, value: int, /) -> bool: ...


@final
class memoryview:
    __slots__ = ("_fixed", "_data", "_follows", "_start", "_stop", "_readonly", "_released", "_hash")

    def __init__(self, object: bytes | bytearray | memoryview) -> None:
        self._fixed = b""
        self._data = _NOTHING
        self._follows = False
        self._start = i64(0)
        self._stop = i64(0)
        self._readonly = True
        self._released = False
        self._hash: int | None = None
        if isinstance(object, bytes):
            self._fixed = object
            self._stop = i64(len(object))
        elif isinstance(object, bytearray):
            self._data = object
            self._follows = True
            self._stop = _WHOLE
            self._readonly = False
        else:
            object._check()
            self._take(object, object._start, object._stop)

    def _take(self, v: memoryview, start: i64, stop: i64) -> None:
        self._fixed = v._fixed
        self._data = v._data
        self._follows = v._follows
        self._start = start
        self._stop = stop
        self._readonly = v._readonly

    def _check(self) -> None:
        if self._released:
            raise ValueError(_RELEASED)

    def _length(self) -> int:
        """The bytes there are now."""
        if not self._follows:
            return int(self._stop - self._start)
        n = min(self._stop, i64(len(self._data))) - self._start
        return int(n) if n > 0 else 0

    # -- items and parts

    def _outside(self, i: int) -> None:
        self._check()
        if (~i if i < 0 else i).bit_length() > 63:
            raise IndexError(_LARGE)
        raise IndexError(_INDEX)

    def _item(self, i: int) -> int:
        x = _byte(self._fixed, self._data, self._follows, self._start, self._stop, i)
        if x < 0:
            self._outside(i)
        return x

    def _part(self, a: int | None, b: int | None) -> memoryview:
        self._check()
        n = self._length()
        lo = 0 if a is None else a
        hi = n if b is None else b
        if lo < 0:
            lo = max(lo + n, 0)
        if hi < 0:
            hi = max(hi + n, 0)
        lo = min(lo, n)
        hi = max(min(hi, n), lo)
        out = memoryview(b"")
        # (all of a view that grows with its bytearray does too)
        out._take(self, self._start + i64(lo), self._stop if lo == 0 and b is None else self._start + i64(hi))
        return out

    def _put(self, i: int, value: int) -> None:
        if self._readonly:
            self._check()
            raise TypeError(_READ_ONLY)
        if value < 0 or value > 255:
            if i >= self._length() or i < -self._length():
                self._outside(i)
            raise ValueError("memoryview: invalid value for format 'B'")
        if not _store(self._data, self._start, self._stop, i, value):
            self._outside(i)

    def _put_part(self, a: int | None, b: int | None, value: bytes | bytearray | memoryview) -> None:
        self._check()
        if self._readonly:
            raise TypeError(_READ_ONLY)
        part = self._part(a, b)
        n = part._length()
        if isinstance(value, memoryview):
            new = value.tobytes()
        elif isinstance(value, bytearray):
            new = bytes(value)
        else:
            new = value
        if len(new) != n:
            raise ValueError("memoryview assignment: lvalue and rvalue have different structures")
        start = int(part._start)
        self._data[start:start + n] = new

    # (v[k] of a slice object k)
    def __getitem__(self, key: slice) -> memoryview:
        start, stop = self._bounds(key)
        return self._part(start, stop)

    def __setitem__(self, key: slice, value: bytes | bytearray | memoryview) -> None:
        if self._readonly:
            self._check()
            raise TypeError(_READ_ONLY)
        start, stop = self._bounds(key)
        self._put_part(start, stop, value)

    def _bounds(self, key: slice) -> tuple[int, int]:
        start, stop, step = key.indices(len(self))
        if step != 1:
            raise NotImplementedError("memoryview: a slice with a step is not supported by Snakehead")
        return start, stop

    def __len__(self) -> int:
        self._check()
        return self._length()

    def __iter__(self) -> Iterator[int]:
        self._check()
        i = 0
        while i < self._length():
            yield self._item(i)
            i += 1

    def __reversed__(self) -> Iterator[int]:
        i = len(self) - 1
        while i >= 0:
            yield self._item(i)
            i -= 1

    def __contains__(self, value: int) -> bool:
        return value in self.tobytes() if 0 <= value <= 255 else False

    # -- the whole of it

    def tobytes(self, order: str | None = "C") -> bytes:
        self._check()
        if order is not None and order not in ("C", "F", "A"):
            raise ValueError("order must be 'C', 'F' or 'A'")
        if self._follows:
            return bytes(self._data[int(self._start):int(min(self._stop, i64(len(self._data))))])
        return self._fixed[int(self._start):int(self._stop)]

    def _bytes(self) -> bytes:
        return self.tobytes()

    def tolist(self) -> list[int]:
        return list(self.tobytes())

    def hex(self, sep: str | None = None, bytes_per_sep: int = 1) -> str:
        text = self.tobytes().hex()
        if sep is None:
            return text
        if len(sep) != 1:
            raise ValueError("sep must be length 1.")
        if ord(sep) > 127:
            raise ValueError("sep must be ASCII.")
        size = 2 * abs(bytes_per_sep)
        if size == 0 or size >= len(text):
            return text
        # (groups are counted from the end, or from the start where the number is negative)
        first = len(text) % size if bytes_per_sep > 0 else 0
        groups = [text[:first]] if first else []
        groups += [text[i:i + size] for i in range(first, len(text), size)]
        return sep.join(groups)

    def index(self, value: int, start: int = 0, stop: int | None = None) -> int:
        data = self.tobytes()
        at = data.find(value, start, len(data) if stop is None else stop) if 0 <= value <= 255 else -1
        if at < 0:
            raise ValueError(_NOT_FOUND)
        return at

    def count(self, value: int) -> int:
        data = self.tobytes()
        return data.count(value) if 0 <= value <= 255 else 0

    def toreadonly(self) -> memoryview:
        out = self._part(None, None)
        out._readonly = True
        return out

    def __eq__(self, other: object) -> bool:
        if isinstance(other, memoryview):
            if self._released or other._released:
                return self is other
            return self.tobytes() == other.tobytes()
        if isinstance(other, bytes):
            return not self._released and self.tobytes() == other
        if isinstance(other, bytearray):
            return not self._released and self.tobytes() == other
        return NotImplemented

    def _same_bytes(self, other: bytes | bytearray) -> bool:
        if self._released:
            return False
        return self.tobytes() == other if isinstance(other, bytes) else self.tobytes() == other

    def __hash__(self) -> int:
        h = self._hash
        if h is None:
            self._check()
            if not self._readonly:
                raise ValueError("cannot hash writable memoryview object")
            if self._follows:
                raise TypeError("unhashable type: 'bytearray'")
            h = hash(self.tobytes())
            self._hash = h
        return h

    # -- its end

    def release(self) -> None:
        self._released = True
        self._readonly = True
        self._follows = False
        self._fixed = b""
        self._data = _NOTHING
        self._start = i64(0)
        self._stop = i64(0)

    def __enter__(self) -> memoryview:
        self._check()
        return self

    def __exit__(self, *args: object) -> None:
        self.release()

    # -- what it is

    @property
    def obj(self) -> bytes | bytearray:
        self._check()
        return self._data if self._follows else self._fixed

    @property
    def nbytes(self) -> int:
        return len(self)

    @property
    def readonly(self) -> bool:
        self._check()
        return self._readonly

    @property
    def format(self) -> str:
        self._check()
        return "B"

    @property
    def itemsize(self) -> int:
        self._check()
        return 1

    @property
    def ndim(self) -> int:
        self._check()
        return 1

    @property
    def shape(self) -> tuple[int, ...]:
        return (len(self),)

    @property
    def strides(self) -> tuple[int, ...]:
        self._check()
        return (1,)

    @property
    def suboffsets(self) -> tuple[int, ...]:
        self._check()
        return ()

    @property
    def c_contiguous(self) -> bool:
        self._check()
        return True

    @property
    def f_contiguous(self) -> bool:
        self._check()
        return True

    @property
    def contiguous(self) -> bool:
        self._check()
        return True


_NOTHING = bytearray()
