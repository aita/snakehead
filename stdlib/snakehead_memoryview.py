# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""The built-in memoryview, of typed code: a module that names it imports it from here (Syntax.Implicit_import), and the
compiler writes v[i], v[a:b] and their assignments as calls of _item, _part, _put and _put_part.

A view of a bytes, a bytearray or an mmap (a Memory), of one dimension and of ints: of bytes, or after cast() of a format of ints. A view of a bytearray follows it, as PyPy's does: what it shows
is the bytearray's bytes as they are now, and fewer of them where the bytearray became shorter. CPython raises
BufferError when a bytearray is resized while a view of it lives (docs/design/span.md, section 3).

With threads, a view's _fixed, _data, _where, _start and _kind stay as they were made, and release() takes its bytes
from sight by _stop alone: whichever of the fields another thread's read sees before and after it, the place it tests is
one of the view's. Memory outside the heap is there for that read too: close() unmaps it only after each thread was at a
safe point, and there is none between the test and the load (snakehead::threading::wait_for_readers). What reads or
writes many bytes holds the memory (Export._hold).

The messages are CPython 3.14's."""
from __future__ import annotations

from collections.abc import Callable, Iterator
from typing import final

from snakehead.pragma import cpp
from snakehead.types import i64

__all__ = ["Export", "Memory", "copied", "memoryview", "put"]

_RELEASED = "operation forbidden on released memoryview object"
_READ_ONLY = "cannot modify read-only memory"
_INDEX = "index out of bounds on dimension 1"
_LARGE = "cannot fit 'int' into an index-sized integer"
_NOT_FOUND = "memoryview.index(x): x not found"

_WHOLE = i64(1) << i64(46)  # (more bytes than any bytearray has: a view with this end grows with its bytearray)


# Where a view's bytes are: in _fixed; in _data, which it follows; or at the addresses _start to _stop, of a Memory
_FIXED = i64(0)
_FOLLOWS = i64(1)
_MAPPED = i64(2)


# One byte of the part [start, stop); -1 where the index is outside
@cpp("snakehead::views::item", raises=False, allocates=None)
def _byte(fixed: bytes, data: bytearray, where: i64, start: i64, stop: i64, index: int, /) -> int: ...


# Stores a byte of 0 to 255; False where the index is outside
@cpp("snakehead::views::store", raises=False, allocates=None)
def _store(data: bytearray, where: i64, start: i64, stop: i64, index: int, value: int, /) -> bool: ...


# An item of a cast view, and one stored (of a value that fits). The kind is an item's size, below zero of a signed one.
# -1 is also given where the index is outside.
@cpp("snakehead::views::word", raises=False, allocates=None)
def _word(fixed: bytes, data: bytearray, where: i64, start: i64, stop: i64, kind: i64, index: int, /) -> int: ...


# The item, or an IndexError
@cpp("snakehead::views::word_there", allocates=None)
def _word_there(fixed: bytes, data: bytearray, where: i64, start: i64, stop: i64, kind: i64, index: int, /) -> int: ...


@cpp("snakehead::views::store_word", raises=False, allocates=None)
def _store_word(data: bytearray, where: i64, start: i64, stop: i64, kind: i64, index: int, value: int, /) -> bool: ...


@cpp("snakehead::structs::native_long", raises=False, pure=True, allocates=None)
def _native_long() -> int: ...


@cpp("snakehead::structs::native_pointer", raises=False, pure=True, allocates=None)
def _native_pointer() -> int: ...


def _size(code: str) -> int:
    """An item's bytes, of a code of _INTS"""
    if code in "Bb":
        return 1
    if code in "Hh":
        return 2
    if code in "Ii":
        return 4
    if code in "Ll":
        return _native_long()
    return 8 if code in "Qq" else _native_pointer()


_INTS = "BbHhIiLlQqNn"


class Export:
    """What the views made of one memoryview(memory) hold: where the bytes are, for as long as they hold it"""

    def __init__(self, memory: Memory, start: i64, stop: i64, readonly: bool) -> None:
        self.memory = memory
        self.start = start
        self.stop = stop
        self.readonly = readonly

    def _count(self, more: int) -> bool:
        """A view was made from another (1), or released (-1). False: all were released before, and there are no more"""
        return True

    def _hold(self) -> None:
        """Keeps the memory there until _let_go(), whatever is released meanwhile"""

    def _let_go(self) -> None:
        pass


class Memory:
    """An object whose bytes are outside the heap, at one place while an Export of it lives (mmap.mmap)"""

    def _exported(self) -> Export:
        raise TypeError("memoryview: a bytes-like object is required")

    def __repr__(self) -> str:
        return "<memory>"


def copied(at: i64, n: int) -> bytes:
    return _copied(at, i64(n))


@cpp("snakehead::views::copied", raises=False, allocates="allocates a bytes")
def _copied(at: i64, n: i64, /) -> bytes: ...


@cpp("snakehead::views::put", raises=False, allocates=None)
def _put(at: i64, data: bytes, /) -> None: ...


def put(at: i64, data: bytes) -> None:
    _put(at, data)


# Into a bytearray, at start; False where it has not so many bytes there
@cpp("snakehead::views::put_into", raises=False, allocates=None)
def _put_into(data: bytearray, start: i64, new: bytes, /) -> bool: ...


# The first n bytes of `new`, to `at` of what a view's `where` says; False where there are not so many
@cpp("snakehead::views::fill_from", raises=False, allocates=None)
def _fill_from(data: bytearray, where: i64, at: i64, new: bytearray, n: i64, /) -> bool: ...


# Of several threads that release one view, True for one
@cpp("snakehead::views::last_use", raises=False, allocates=None)
def _last_use(live: bytearray, /) -> bool: ...


@final
class memoryview:
    __slots__ = ("_fixed", "_data", "_where", "_export", "_live", "_start", "_stop", "_kind", "_format", "_readonly", "_released", "_hashed", "_hash")

    def __init__(self, object: bytes | bytearray | memoryview | Memory) -> None:
        self._fixed = b""
        self._data = _NOTHING
        self._where = _FIXED
        self._export: Export | None = None
        self._live = _NOTHING
        self._start = i64(0)
        self._stop = i64(0)
        self._kind = i64(1)
        self._format = "B"
        self._readonly = True
        self._released = False
        self._hashed = False
        self._hash = 0
        if isinstance(object, bytes):
            self._fixed = object
            self._stop = i64(len(object))
        elif isinstance(object, bytearray):
            self._data = object
            self._where = _FOLLOWS
            self._stop = _WHOLE
            self._readonly = False
        elif isinstance(object, Memory):
            export = object._exported()
            self._where = _MAPPED
            self._export = export
            self._live = bytearray(b"\1")
            self._start = export.start
            self._stop = export.stop
            self._readonly = export.readonly
        else:
            object._check()
            self._take(object, object._start, object._stop)

    def _take(self, v: memoryview, start: i64, stop: i64) -> None:
        self._fixed = v._fixed
        self._data = v._data
        self._where = v._where
        export = v._export
        if export is not None:
            if v._released or not export._count(1):
                raise ValueError(_RELEASED)
            self._export = export
            self._live = bytearray(b"\1")
        elif v._where == _MAPPED:   # (released)
            raise ValueError(_RELEASED)
        self._start = start
        self._stop = stop
        self._kind = v._kind
        self._format = v._format
        self._readonly = v._readonly

    def _check(self) -> None:
        if self._released:
            raise ValueError(_RELEASED)

    def _shared(self) -> Export:
        """Of a Memory: what holds it"""
        export = self._export
        if export is None or self._released:
            raise ValueError(_RELEASED)
        return export

    def _length(self) -> int:
        """The items there are now."""
        n = (min(self._stop, i64(len(self._data))) if self._where == _FOLLOWS else self._stop) - self._start
        if n <= 0:
            return 0
        return int(n) if self._kind == 1 else int(n) // self._width()

    def _width(self) -> int:
        """An item's bytes."""
        return abs(int(self._kind))

    # -- items and parts

    def _outside(self, i: int) -> None:
        self._check()
        if (~i if i < 0 else i).bit_length() > 63:
            raise IndexError(_LARGE)
        raise IndexError(_INDEX)

    def _item(self, i: int) -> int:
        if self._kind == 1:
            x = _byte(self._fixed, self._data, self._where, self._start, self._stop, i)
            if x < 0:
                self._outside(i)
            return x
        x = _word(self._fixed, self._data, self._where, self._start, self._stop, self._kind, i)
        if x == -1:
            n = self._length()
            if i >= n or i < -n:
                self._outside(i)
            # (or there was none at that moment alone: a bytearray that another thread makes shorter and longer)
            return _word_there(self._fixed, self._data, self._where, self._start, self._stop, self._kind, i)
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
        size = self._width()
        # (all of a view that grows with its bytearray does too)
        out._take(self, self._start + i64(lo * size), self._stop if lo == 0 and b is None else self._start + i64(hi * size))
        return out

    def _put(self, i: int, value: int) -> None:
        if self._readonly:
            self._check()
            raise TypeError(_READ_ONLY)
        kind = self._kind
        if kind < 0:
            fits = (~value if value < 0 else value).bit_length() < 8 * self._width()
        else:   # (no 1 << 64: an int may have 64 bits, or 32)
            fits = 0 <= value <= 255 if kind == 1 else value >= 0 and value.bit_length() <= 8 * self._width()
        if not fits:
            if i >= self._length() or i < -self._length():
                self._outside(i)
            raise ValueError(f"memoryview: invalid value for format '{self._code()}'")
        if not (_store(self._data, self._where, self._start, self._stop, i, value) if kind == 1 else
                _store_word(self._data, self._where, self._start, self._stop, kind, i, value)):
            self._outside(i)

    def _put_part(self, a: int | None, b: int | None, value: bytes | bytearray | memoryview) -> None:
        self._check()
        if self._readonly:
            raise TypeError(_READ_ONLY)
        part = self._part(a, b)
        n = part._length() * self._width()
        first = part._start
        part.release()
        code = "B"
        if isinstance(value, memoryview):
            new = value.tobytes()
            code = value._code()
        elif isinstance(value, bytearray):
            new = bytes(value)
        else:
            new = value
        if len(new) != n or code != self._code():
            raise ValueError("memoryview assignment: lvalue and rvalue have different structures")
        self._fill(first, new)

    def _fill(self, start: i64, new: bytes) -> None:
        """Writes bytes whose places were tested"""
        if self._where == _MAPPED:
            export = self._shared()
            export._hold()
            _put(start, new)
            export._let_go()
        elif not _put_into(self._data, start, new):
            raise ValueError("the buffer became shorter while it was written")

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
        n = self._length()
        i = 0
        while i < self._length():
            yield self._item(i)
            i += 1
        if i < n:
            self._check()

    def __reversed__(self) -> Iterator[int]:
        i = len(self) - 1
        while i >= 0:
            yield self._item(i)
            i -= 1

    def __contains__(self, value: int) -> bool:
        return self.count(value) > 0

    # -- the whole of it

    def tobytes(self, order: str | None = "C") -> bytes:
        self._check()
        if order is not None and order not in ("C", "F", "A"):
            raise ValueError("order must be 'C', 'F' or 'A'")
        if self._where == _MAPPED:
            return self._mapped(0, self._length() * self._width())
        start = int(self._start)
        stop = start + self._length() * self._width()
        data = bytes(self._data[start:stop]) if self._where == _FOLLOWS else self._fixed[start:stop]
        self._check()
        return data

    def _mapped(self, at: int, n: int) -> bytes:
        """A copy of n bytes that the view has at `at`"""
        export = self._shared()
        export._hold()
        try:
            return _copied(self._start + i64(at), i64(n))
        finally:
            export._let_go()

    def _bytes(self) -> bytes:
        return self.tobytes()

    def tolist(self) -> list[int]:
        data = self.tobytes()
        if self._kind == 1:
            return list(data)
        stop = i64(len(data))
        return [_word(data, _NOTHING, _FIXED, i64(0), stop, self._kind, i) for i in range(len(data) // self._width())]

    def _code(self) -> str:
        return self._format[-1]

    def cast(self, format: str) -> memoryview:
        """The same bytes as items of another format: from bytes to ints of any size, or back. (CPython also has
        floats, characters and more dimensions.)"""
        self._check()
        code = format[-1:]
        if code == "" or len(format) > 2 or len(format) == 2 and format[0] != "@" or code not in _INTS + "cPfde?":
            raise ValueError("memoryview: destination format must be a native single character format prefixed with an optional '@'")
        if code not in _INTS:
            raise NotImplementedError(f"memoryview: a view of format '{code}' is not supported by Snakehead, which has those of ints")
        size = _size(code)
        if self._width() != 1 and size != 1:
            raise TypeError("memoryview: cannot cast between two non-byte formats")
        if self._length() * self._width() % size != 0:
            raise TypeError("memoryview: length is not a multiple of itemsize")
        out = self._part(None, None)
        out._kind = i64(size if code in "BHILQN" else -size)
        out._format = format
        return out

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
        if self._kind != 1:
            items = self.tolist()
            n = len(items)
            first = max(start + n, 0) if start < 0 else start
            last = n if stop is None else min(stop + n if stop < 0 else stop, n)
            for i in range(first, last):
                if items[i] == value:
                    return i
            raise ValueError(_NOT_FOUND)
        data = self.tobytes()
        at = data.find(value, start, len(data) if stop is None else stop) if 0 <= value <= 255 else -1
        if at < 0:
            raise ValueError(_NOT_FOUND)
        return at

    def count(self, value: int) -> int:
        if self._kind != 1:
            return self.tolist().count(value)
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
            return self.tobytes() == other.tobytes() if self._code() == other._code() else self.tolist() == other.tolist()
        if isinstance(other, bytes):
            return self._same_bytes(other)
        if isinstance(other, bytearray):
            return self._same_bytes(other)
        return NotImplemented

    def _same_bytes(self, other: bytes | bytearray) -> bool:
        if self._released:
            return False
        if self._kind != 1:
            return self.tolist() == memoryview(other).tolist()
        return self.tobytes() == other if isinstance(other, bytes) else self.tobytes() == other

    def _same_as_left(self, other: bytes | bytearray) -> bool:
        """other == self"""
        if isinstance(other, bytearray) and not self._released:
            return self.tobytes() == other
        return self._same_bytes(other)

    def __hash__(self) -> int:
        h = self._hash
        if not self._hashed:
            self._check()
            if not self._readonly:
                raise ValueError("cannot hash writable memoryview object")
            if self._width() != 1:
                raise ValueError("memoryview: hashing is restricted to formats 'B', 'b' or 'c'")
            if self._where == _FOLLOWS:
                raise TypeError("unhashable type: 'bytearray'")
            h = hash(self.tobytes())
            self._hash = h
            self._hashed = True
        return h

    # -- struct's reads and writes (Struct_expand): of bytes, whatever the items are

    def _byte_count(self) -> int:
        self._check()
        return self._length() * self._width()

    def _window(self, at: int, size: int) -> bytes:
        """What holds the bytes [at, at + size) of the view: from _window_from(at) in it"""
        if self._where == _FIXED:
            return self._fixed
        if self._where == _MAPPED:
            return self._mapped(at, size)
        first = int(self._start) + at
        data = bytes(self._data[first:first + size])
        if len(data) != size:
            raise IndexError("the buffer became shorter while it was unpacked")
        return data

    def _window_from(self, at: int) -> int:
        return int(self._start) + at if self._where == _FIXED else 0

    def _place(self, at: int) -> int:
        """Where the byte is in what _writable() gives"""
        return int(self._start) + at if self._where == _FOLLOWS else 0

    def _packed(self, at: int, data: bytearray) -> None:
        """What pack_into(), of the offset at, wrote into what _writable() gave"""
        if self._where == _MAPPED:
            self._fill_from(self._start + i64(at if at >= 0 else at + self._byte_count()), data, len(data))

    def _writable(self, size: int) -> bytearray:
        if self._readonly:
            raise TypeError("argument must be read-write bytes-like object, not memoryview")
        return self._data if self._where == _FOLLOWS else bytearray(size)

    def _filled_by(self, readinto: Callable[[bytearray], int]) -> int:
        """f.readinto(self)"""
        if self._readonly:
            raise TypeError("readinto() argument must be read-write bytes-like object, not memoryview")
        data = bytearray(self._length() * self._width())
        n = readinto(data)
        self._fill_from(self._start, data, n)
        return n

    def _fill_from(self, start: i64, data: bytearray, n: int) -> None:
        """_fill(), of the first bytes of a bytearray made for it"""
        export = self._export
        if export is not None:
            export._hold()
        elif self._where == _MAPPED:   # (released while the bytes were read)
            raise ValueError(_RELEASED)
        there = _fill_from(self._data, self._where, start, data, i64(n))
        if export is not None:
            export._let_go()
        if not there:
            raise ValueError("the buffer became shorter while it was written")

    # -- its end

    def release(self) -> None:
        self._released = True
        self._readonly = True
        self._stop = i64(0)   # (alone: other threads may be reading, as above. The bytes are let go of with the view)
        export = self._export
        if export is not None and _last_use(self._live):
            export._count(-1)   # (after _stop: close() may come from here on)
        # (a view made of this one and never released is counted until the export is freed: a released view does not keep it)
        self._export = None

    def __enter__(self) -> memoryview:
        self._check()
        return self

    def __exit__(self, *args: object) -> None:
        self.release()

    # -- what it is

    @property
    def obj(self) -> bytes | bytearray | Memory:
        self._check()
        if self._where == _MAPPED:
            return self._shared().memory
        return self._data if self._where == _FOLLOWS else self._fixed

    @property
    def nbytes(self) -> int:
        return len(self) * self._width()

    @property
    def readonly(self) -> bool:
        self._check()
        return self._readonly

    @property
    def format(self) -> str:
        self._check()
        return self._format

    @property
    def itemsize(self) -> int:
        self._check()
        return self._width()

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
        return (self._width(),)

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
