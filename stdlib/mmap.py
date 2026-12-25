# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""mmap: a file's bytes, or anonymous memory, in the program's address space.

m[i], m[a:b], find() and the rest copy what they give; memoryview(m) does not, and is the fast way to read or write many
places (its cast() too). close() raises CPython's BufferError while such a view is in use: where views were made, it collects
first, to know (docs/design/span.md, section 4).

Narrower than CPython's: no resize(), no slice with a step, no tagname or trackfd. A file that another program makes shorter ends
this one with a SIGBUS where a page of it that is gone is read, as it ends CPython.

The messages are CPython 3.14's Modules/mmapmodule.c. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository)."""
from __future__ import annotations

from collections.abc import Iterator
from typing import Final, overload

from gc import collect
from snakehead.pragma import cpp
from snakehead_files import check_signals, os_error
from snakehead_memoryview import Export, Memory, copied, put
from snakehead_system import ffi, lib
from snakehead.types import i64

__all__ = ["ACCESS_COPY", "ACCESS_DEFAULT", "ACCESS_READ", "ACCESS_WRITE", "ALLOCATIONGRANULARITY", "MADV_DONTNEED", "MADV_HUGEPAGE",
           "MADV_NORMAL", "MADV_RANDOM", "MADV_SEQUENTIAL", "MADV_WILLNEED", "MAP_ANON", "MAP_ANONYMOUS", "MAP_POPULATE",
           "MAP_PRIVATE", "MAP_SHARED", "PAGESIZE", "PROT_EXEC", "PROT_READ", "PROT_WRITE", "error", "mmap"]

ACCESS_DEFAULT: Final = 0
ACCESS_READ: Final = 1
ACCESS_WRITE: Final = 2
ACCESS_COPY: Final = 3

PROT_READ: Final = 1
PROT_WRITE: Final = 2
PROT_EXEC: Final = 4

MADV_NORMAL: Final = 0
MADV_RANDOM: Final = 1
MADV_SEQUENTIAL: Final = 2
MADV_WILLNEED: Final = 3
MADV_DONTNEED: Final = 4

# (0 where the system has none; of MADV_HUGEPAGE, a number that madvise() refuses)
MAP_SHARED: int = lib.map_constant(0)
MAP_PRIVATE: int = lib.map_constant(1)
MAP_ANONYMOUS: int = lib.map_constant(2)
MAP_ANON: int = MAP_ANONYMOUS
MAP_POPULATE: int = lib.map_constant(3)
MADV_HUGEPAGE: int = lib.map_constant(4)
PAGESIZE: int = lib.map_constant(5)
ALLOCATIONGRANULARITY: int = lib.map_constant(6)

error = OSError

_CLOSED = "mmap closed or invalid"
_READ_ONLY = "mmap can't modify a readonly memory map."


@cpp("snakehead::views::wait_for_readers", raises=False, allocates=None, waits=True)
def _wait_for_readers() -> bool: ...


class _Views(Export):
    """The system layer counts it until the collector frees it."""

    def __init__(self, memory: mmap, start: i64, stop: i64, readonly: bool) -> None:
        super().__init__(memory, start, stop, readonly)
        self._held = ffi.gc(lib.export_new(memory._map), lib.export_free)
        self._of = memory._map

    def _count(self, more: int) -> bool:
        return lib.export_count(self._held, more) != 0

    def _hold(self) -> None:
        if lib.map_pin(self._of) == 0:   # (closed since the view was released)
            raise ValueError("operation forbidden on released memoryview object")

    def _let_go(self) -> None:
        lib.map_unpin(self._of)


class mmap(Memory):
    def __init__(self, fileno: int, length: int, flags: int | None = None, prot: int | None = None, access: int = ACCESS_DEFAULT,
                 offset: int = 0) -> None:
        if length < 0:
            raise OverflowError("memory mapped length must be positive")
        if offset < 0:
            raise OverflowError("memory mapped offset must be positive")
        if access != ACCESS_DEFAULT and (flags is not None and flags != MAP_SHARED or prot is not None and prot != PROT_READ | PROT_WRITE):
            raise ValueError("mmap can't specify both access and flags, prot.")
        how = 1
        protection = PROT_READ | PROT_WRITE
        if access == ACCESS_READ:
            protection = PROT_READ
        elif access == ACCESS_COPY:
            how = 2
        elif access == ACCESS_DEFAULT:
            if flags is not None:
                how = 256 + flags
            if prot is not None:
                protection = prot
            if protection & 3 == PROT_READ:
                access = ACCESS_READ
            elif protection & 3 == PROT_WRITE:
                access = ACCESS_WRITE
        elif access != ACCESS_WRITE:
            raise ValueError("mmap invalid access parameter.")
        self._map = ffi.gc(lib.map_new(fileno, length, how, protection, offset), lib.map_free)
        self._access = access
        self._offset = offset
        self._pos = 0
        failed = lib.map_failed(self._map)
        if failed == 1:
            raise ValueError("mmap length is greater than file size")
        if failed == 2:
            raise ValueError("mmap offset is greater than file size")
        if failed == 3:
            raise ValueError("cannot mmap an empty file")
        if failed != 0:
            raise os_error(failed)
        self._length: int = lib.map_length(self._map)
        self._base = i64(lib.map_address(self._map, 2)) << i64(48) | i64(lib.map_address(self._map, 1)) << i64(24) | i64(lib.map_address(self._map, 0))

    # (Each operation holds the memory from _pin() to unpin, so that another thread's close() cannot take it away.)

    def _pin(self) -> None:
        if lib.map_pin(self._map) == 0:
            raise ValueError(_CLOSED)

    def _open(self) -> None:
        if self.closed:
            raise ValueError(_CLOSED)

    def _writable(self) -> None:
        if self._access == ACCESS_READ:
            raise TypeError(_READ_ONLY)

    def _copy(self, at: int, n: int) -> bytes:
        self._pin()
        try:
            return copied(self._base + i64(at), n)
        finally:
            lib.map_unpin(self._map)

    def _store(self, at: int, data: bytes) -> None:
        self._pin()
        put(self._base + i64(at), data)
        lib.map_unpin(self._map)

    def _exported(self) -> Export:
        self._pin()
        try:
            return _Views(self, self._base, self._base + i64(self._length), self._access == ACCESS_READ)
        finally:
            lib.map_unpin(self._map)

    def _place(self, i: int) -> int:
        self._open()
        if (~i if i < 0 else i).bit_length() > 63:
            raise IndexError("cannot fit 'int' into an index-sized integer")
        at = i + self._length if i < 0 else i
        if at < 0 or at >= self._length:
            raise IndexError("mmap index out of range")
        return at

    def _bounds(self, key: slice) -> tuple[int, int]:
        self._open()
        start, stop, step = key.indices(self._length)
        if step != 1:
            raise NotImplementedError("mmap: a slice with a step is not supported by Snakehead")
        return start, max(start, stop)

    def __len__(self) -> int:
        self._open()
        return self._length

    @overload
    def __getitem__(self, key: int) -> int: ...
    @overload
    def __getitem__(self, key: slice) -> bytes: ...
    def __getitem__(self, key: int | slice) -> int | bytes:
        if isinstance(key, int):
            return self._copy(self._place(key), 1)[0]
        start, stop = self._bounds(key)
        return self._copy(start, stop - start)

    @overload
    def __setitem__(self, key: int, value: int) -> None: ...
    @overload
    def __setitem__(self, key: slice, value: bytes) -> None: ...
    def __setitem__(self, key: int | slice, value: int | bytes) -> None:
        self._open()
        self._writable()
        if isinstance(key, int):
            at = self._place(key)
            if isinstance(value, int):
                if value < 0 or value > 255:
                    raise ValueError("mmap item value must be in range(0, 256)")
                self._store(at, bytes([value]))
            else:
                raise TypeError("mmap item value must be an int")
        else:
            start, stop = self._bounds(key)
            if isinstance(value, bytes):
                if len(value) != stop - start:
                    raise IndexError("mmap slice assignment is wrong size")
                self._store(start, value)
            else:
                raise TypeError("a bytes-like object is required, not 'int'")

    def __iter__(self) -> Iterator[bytes]:
        """Each byte as a bytes, as CPython's."""
        i = 0
        while i < len(self):
            yield self._copy(i, 1)
            i += 1

    def _find(self, sub: bytes, start: int, stop: int, last: int) -> int:
        if (~start if start < 0 else start).bit_length() > 63 or (~stop if stop < 0 else stop).bit_length() > 63:
            raise OverflowError("Python int too large to convert to C ssize_t")
        n = self._length
        start = max(start + n, 0) if start < 0 else min(start, n)
        stop = max(stop + n, 0) if stop < 0 else min(stop, n)
        self._pin()
        at = lib.map_find(self._map, sub, len(sub), start, stop, last)
        lib.map_unpin(self._map)
        return at

    def find(self, sub: bytes, start: int | None = None, stop: int | None = None, /) -> int:
        return self._find(sub, self._pos if start is None else start, self._length if stop is None else stop, 0)

    def rfind(self, sub: bytes, start: int | None = None, stop: int | None = None, /) -> int:
        return self._find(sub, self._pos if start is None else start, self._length if stop is None else stop, 1)

    # -- as a file

    def tell(self) -> int:
        self._open()
        return self._pos

    def seek(self, pos: int, whence: int = 0, /) -> int:
        self._open()
        if whence < 0 or whence > 2:
            raise ValueError("unknown seek type")
        at = pos if whence == 0 else self._pos + pos if whence == 1 else self._length + pos
        if at < 0 or at > self._length:
            raise ValueError("seek out of range")
        self._pos = at
        return at

    def seekable(self) -> bool:
        return True

    def read(self, n: int | None = None, /) -> bytes:
        self._open()
        left = max(self._length - self._pos, 0)
        size = left if n is None or n < 0 or n > left else n
        data = self._copy(self._pos, size)
        self._pos += size
        return data

    def read_byte(self) -> int:
        self._open()
        if self._pos >= self._length:
            raise ValueError("read byte out of range")
        x = self._copy(self._pos, 1)[0]
        self._pos += 1
        return x

    def readline(self) -> bytes:
        self._open()
        at = self._find(b"\n", self._pos, self._length, 0)
        end = self._length if at < 0 else at + 1
        data = self._copy(self._pos, end - self._pos)
        self._pos = end
        return data

    def write(self, data: bytes, /) -> int:
        self._open()
        self._writable()
        if self._pos + len(data) > self._length:
            raise ValueError("data out of range")
        self._store(self._pos, data)
        self._pos += len(data)
        return len(data)

    def write_byte(self, byte: int, /) -> None:
        self._open()
        if byte > 255:
            raise OverflowError("unsigned byte integer is greater than maximum")
        if byte < 0:
            raise OverflowError("unsigned byte integer is less than minimum")
        self._writable()
        if self._pos >= self._length:
            raise ValueError("write byte out of range")
        self._store(self._pos, bytes([byte]))
        self._pos += 1

    def move(self, dest: int, src: int, count: int, /) -> None:
        self._open()
        self._writable()
        n = self._length
        if dest < 0 or src < 0 or count < 0 or n - dest < count or n - src < count:
            raise ValueError("source, destination, or count out of range")
        self._pin()
        lib.map_move(self._map, dest, src, count)
        lib.map_unpin(self._map)

    def size(self) -> int:
        self._open()
        n = lib.map_size(self._map)
        if n < 0:
            raise os_error(n)
        return n

    def flush(self, offset: int = 0, size: int | None = None, /) -> None:
        self._open()
        n = self._length - offset if size is None else size
        if n < 0 or offset < 0 or self._length - offset < n:
            raise ValueError("flush values out of range")
        if self._access == ACCESS_READ or self._access == ACCESS_COPY:
            return
        self._pin()
        r = lib.map_flush(self._map, offset, n)
        lib.map_unpin(self._map)
        if r < 0:
            raise os_error(r)

    def madvise(self, option: int, start: int = 0, length: int | None = None, /) -> None:
        self._open()
        n = self._length if length is None else length
        if start < 0 or start >= self._length:
            raise ValueError("madvise start out of bounds")
        if n < 0:
            raise ValueError("madvise length invalid")
        self._pin()
        r = lib.map_advise(self._map, option, start, min(n, self._length - start))
        lib.map_unpin(self._map)
        if r < 0:
            raise os_error(r)

    # -- its end

    @property
    def closed(self) -> bool:
        if lib.map_pin(self._map) == 0:
            return True
        lib.map_unpin(self._map)
        return False

    def close(self) -> None:
        if lib.map_exports(self._map) > 0:
            collect()   # (the views that the program let go of are gone then)
        r = lib.map_close(self._map)
        while r < 0:
            check_signals()
            r = lib.map_close(self._map)
        if r == 0:
            raise BufferError("cannot close exported pointers exist")
        if r == 2:
            # Views were made of it, and all are released: another thread may be in the read of an item yet.
            # (Ctrl+C ends the wait: the mapping is closed then, and its memory goes with a further close() or the object.)
            while not _wait_for_readers():
                check_signals()
            lib.map_unmap(self._map)

    def __enter__(self) -> mmap:
        self._open()
        return self

    def __exit__(self, *args: object) -> None:
        self.close()

    def __repr__(self) -> str:
        if self.closed:
            return "<mmap.mmap closed=True>"
        access = ("ACCESS_DEFAULT", "ACCESS_READ", "ACCESS_WRITE", "ACCESS_COPY")[self._access]
        return f"<mmap.mmap closed=False, access={access}, length={self._length}, pos={self._pos}, offset={self._offset}>"
