# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body, overload-overlap"
"""io: open() and the classes of files, over the system's functions in snakehead_system.

Files of bytes: FileIO (the descriptor alone), BufferedReader, BufferedWriter and BufferedRandom over
one, and BytesIO in memory. Files of text: TextIOWrapper over one of those, and StringIO in memory.
input() and the files of sys, which the compiler reads as calls of _sys_stdin() and the like. The
design is docs/design/files.md: a call that a signal interrupted takes a safe point, which raises
KeyboardInterrupt after a Ctrl+C, and is made again (PEP 475); the bytes a writer holds are in C
memory (sys_file), so that a file the program let go of is flushed and closed when the collector
finds it, and those still open at the program's end then.

Narrower than typeshed: a path is a str or a PathLike of one; write() takes a bytes; readinto() a bytearray; no
opener=, detach() or memoryview; the buffered classes take a FileIO; newlines is no tuple; no weak references, and no
attributes set on a file but its own. UnsupportedOperation derives from OSError alone (a class has
one base), where CPython's is a ValueError too.

The behaviour, the messages and the public docstrings are CPython 3.14's Lib/_pyio.py and
Modules/_io. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the buffers, and the calls of the system through snakehead.ffi.
"""

from collections.abc import Iterator
from types import TracebackType
from typing import Annotated, Final, Literal, TypeAlias, overload

from snakehead_system import ffi, lib
from snakehead.pragma import cpp
from snakehead_files import EINTR, PathLike, check_signals, encode_path, fspath, os_error, path_error

__all__ = ["BufferedFile", "DEFAULT_BUFFER_SIZE", "SEEK_CUR", "SEEK_END", "SEEK_SET", "BufferedIOBase", "BufferedRandom",
           "BufferedReader", "BufferedWriter", "BytesIO", "FileIO", "IOBase", "RawIOBase", "StringIO",
           "TextIOBase", "TextIOWrapper", "UnsupportedOperation", "open", "open_as", "open_dynamic",
           # what the compiler reads for typing.BinaryIO, input() and sys's files (a C++ module exports
           # the names of __all__ alone)
           "_BinaryBase", "_sys_stderr", "_sys_stdin", "_sys_stdout", "_now_sys_stdout", "_now_sys_stderr",
           "_set_sys_stdout", "_set_sys_stderr", "_own_sys_stdout", "_own_sys_stderr", "input"]

DEFAULT_BUFFER_SIZE: Final = 131072

SEEK_SET: Final = 0
SEEK_CUR: Final = 1
SEEK_END: Final = 2

# The flags of sys_open (snakehead_system_build.py)
_READ: Final = 1
_WRITE: Final = 2
_CREATE: Final = 4
_EXCL: Final = 8
_TRUNC: Final = 16
_APPEND: Final = 32


class UnsupportedOperation(OSError):
    pass


# -- the system ----------------------------------------------------------------------------


@cpp("snakehead::unset_bytes", raises=False, allocates="allocates a bytes")
def _room(n: int, /) -> bytes:
    """A bytes of n bytes, for what is read from a file: what is in it before is nothing's, so the rest is cut off."""
    ...


@cpp("snakehead::give_back", raises=False, allocates=None)
def _give_back(data: bytes, /) -> None:
    """The memory of a bytes that nothing refers to any more, for the next one of its size."""
    ...


@cpp("snakehead::put_bytes", raises=False, allocates=None)
def _put(to: bytearray, data: bytes, start: int, n: int, /) -> None:
    """n bytes of data, from start on, at the start of a bytearray that has room for them (as many as fit)."""
    ...


@cpp("snakehead::ffi::of_ascii", raises=False, allocates="allocates a cdata")
def _ascii_of(text: str, /) -> Annotated[ffi.CData, "char *"] | None:
    """The characters of an ASCII str, for a C function that reads them; None for any other (and on the register VM)."""
    ...


@cpp("snakehead::request_collection", raises=False, allocates=None)
def _request_collection() -> None:
    """A whole collection at the program's next safe point."""
    ...


@cpp("snakehead::threading::claim", raises=False, allocates=None, waits=True)
def _claim(file: IOBase) -> bool:
    """The file for this thread alone, once no other has it; False where this one has it already."""
    ...


@cpp("snakehead::threading::unclaim", raises=False, allocates=None)
def _leave(file: IOBase) -> None: ...


# The same for a few statements that raise nothing and wait for nothing, with no try and no thread
# noted: where another thread has the file, False at once.
@cpp("snakehead::threading::claim_now", raises=False, allocates=None)
def _claim_now(file: IOBase) -> bool: ...


@cpp("snakehead::threading::unclaim_now", raises=False, allocates=None)
def _leave_now(file: IOBase) -> None: ...


# -- the base classes ----------------------------------------------------------------------


class IOBase:
    """The abstract base class for all I/O classes.

    This class provides dummy implementations for many methods that
    derived classes can override selectively; the default implementations
    represent a file that cannot be read, written or seeked.
    """

    # In a program with threads one of them at a time is in an operation of a buffered or a text file
    # that reads, between _enter() and _leave(): _held is the lock's state, _holder the thread.

    def __init__(self) -> None:
        self._closed = False
        self._held = 0
        self._holder = 0

    @property
    def closed(self) -> bool:
        return self._closed

    def _check_closed(self) -> None:
        if self.closed:
            raise ValueError("I/O operation on closed file.")

    def _enter(self) -> None:
        if not _claim(self):
            raise RuntimeError("reentrant call inside " + self._own_repr())   # (from a signal's handler)

    def _own_repr(self) -> str:
        return ""

    def close(self) -> None:
        """Flush and close the IO object.

        This method has no effect if the file is already closed.
        """
        if not self._closed:
            try:
                self.flush()
            finally:
                self._closed = True

    def flush(self) -> None:
        """Flush write buffers, if applicable.

        This is not implemented for read-only and non-blocking streams.
        """
        self._check_closed()

    def fileno(self) -> int:
        """Return underlying file descriptor if one exists.

        Raise OSError if the IO object does not use a file descriptor.
        """
        raise UnsupportedOperation("fileno")

    def isatty(self) -> bool:
        """Return whether this is an 'interactive' stream.

        Return False if it can't be determined.
        """
        self._check_closed()
        return False

    def readable(self) -> bool:
        """Return whether object was opened for reading.

        If False, read() will raise OSError.
        """
        return False

    def writable(self) -> bool:
        """Return whether object was opened for writing.

        If False, write() will raise OSError.
        """
        return False

    def seekable(self) -> bool:
        """Return whether object supports random access.

        If False, seek(), tell() and truncate() will raise OSError.
        This method may need to do a test seek().
        """
        return False

    def seek(self, offset: int, whence: int = 0, /) -> int:
        """Change the stream position to the given byte offset.

          offset
            The stream position, relative to 'whence'.
          whence
            The relative position to seek from.

        The offset is interpreted relative to the position indicated by whence.
        Values for whence are:

        * os.SEEK_SET or 0 -- start of stream (the default); offset should be zero or positive
        * os.SEEK_CUR or 1 -- current stream position; offset may be negative
        * os.SEEK_END or 2 -- end of stream; offset is usually negative

        Return the new absolute position.
        """
        raise UnsupportedOperation("seek")

    def tell(self) -> int:
        """Return current stream position."""
        return self.seek(0, 1)

    def truncate(self, size: int | None = None, /) -> int:
        """Truncate file to size bytes.

        File pointer is left unchanged. Size defaults to the current IO position
        as reported by tell(). Return the new size.
        """
        raise UnsupportedOperation("truncate")

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> None:
        self.close()


class _BinaryBase(IOBase):
    """What the files of bytes share: the lines, over read()."""

    def read(self, size: int | None = -1, /) -> bytes:
        """Read and return up to size bytes, where size is an int."""
        raise UnsupportedOperation("read")

    def write(self, data: bytes, /) -> int:
        """Write buffer b to the IO stream.

        Return the number of bytes written, which is always
        the length of b in bytes.
        """
        raise UnsupportedOperation("write")

    def readline(self, size: int | None = -1, /) -> bytes:
        """Read and return a line from the stream.

        If size is specified, at most size bytes will be read.

        The line terminator is always b'\\n' for binary files; for text
        files, the newlines argument to open can be used to select the line
        terminator(s) recognized.
        """
        self._check_closed()
        limit = -1 if size is None else size
        line = bytearray()
        while limit < 0 or len(line) < limit:
            b = self.read(1)
            if not b:
                break
            line += b
            if b == b"\n":
                break
        return bytes(line)

    def readlines(self, hint: int | None = -1, /) -> list[bytes]:
        """Return a list of lines from the stream.

        hint can be specified to control the number of lines read: no more
        lines will be read if the total size (in bytes/characters) of all
        lines so far exceeds hint.
        """
        return self._snk_readlines(hint)

    def _snk_readlines(self, hint: int | None) -> list[bytes]:
        self._check_closed()
        most = -1 if hint is None else hint
        lines: list[bytes] = []
        n = 0
        while True:
            line = self.readline()
            if not line:
                return lines
            lines.append(line)
            n += len(line)
            if most > 0 and n > most:
                return lines

    def writelines(self, lines: Iterator[bytes], /) -> None:
        """Write a list of lines to stream.

        Line separators are not added, so it is usual for each of the
        lines provided to have a line separator at the end.
        """
        self._check_closed()
        for line in lines:
            self.write(line)

    def __iter__(self) -> Iterator[bytes]:
        self._check_closed()
        while True:
            line = self.readline()
            if not line:
                return
            yield line

    def __next__(self) -> bytes:
        line = self.readline()
        if not line:
            raise StopIteration
        return line

    # The methods the compiler calls on a file without a name (Types.unnamed_file)

    def _snk_then_close_first(self) -> Iterator[bytes]:
        try:
            line = self.readline()
        finally:
            self.close()
        if line:
            yield line

    def _snk_then_close___next__(self) -> bytes:
        try:
            return self.__next__()
        finally:
            self.close()

    def _snk_then_close_iterate(self) -> Iterator[bytes]:
        try:
            while True:
                line = self.readline()
                if not line:
                    return
                yield line
        finally:
            self.close()

    def _snk_then_close_read(self, size: int | None = -1, /) -> bytes:
        try:
            return self.read(size)
        finally:
            self.close()

    def _snk_then_close_readline(self, size: int | None = -1, /) -> bytes:
        try:
            return self.readline(size)
        finally:
            self.close()

    def _snk_then_close_readlines(self, hint: int | None = -1, /) -> list[bytes]:
        try:
            return self._snk_readlines(hint)  # (a computed setattr() may store another readlines)
        finally:
            self.close()

    def _snk_then_close_write(self, data: bytes, /) -> int:
        try:
            return self.write(data)
        finally:
            try:
                self.close()
            except OSError as e:
                _ignored(f"<_io.{type(self).__name__}>", e)

    def _snk_then_close_writelines(self, lines: Iterator[bytes], /) -> None:
        try:
            self.writelines(lines)
        finally:
            try:
                self.close()
            except OSError as e:
                _ignored(f"<_io.{type(self).__name__}>", e)


class RawIOBase(_BinaryBase):
    """Base class for raw binary I/O."""

    def readall(self) -> bytes:
        """Read until EOF, using multiple read() call."""
        raise UnsupportedOperation("readall")


class BufferedIOBase(_BinaryBase):
    """Base class for buffered IO objects.

    The main difference with RawIOBase is that the read() method
    supports omitting the size argument, and does not have a default
    implementation that defers to readinto().
    """

    def read1(self, size: int | None = -1, /) -> bytes:
        """Read and return up to size bytes, with at most one read() call to the underlying raw stream.

        Return an empty bytes object on EOF.
        A short result does not imply that EOF is imminent.
        """
        raise UnsupportedOperation("read1")

    def _piece(self, n: int) -> bytes:
        """read1(n) for a text layer; a BufferedReader's own fills its buffer."""
        return self.read1(n)

    def readinto(self, buffer: bytearray, /) -> int:
        data = self.read(len(buffer))
        buffer[: len(data)] = data
        return len(data)

    def readinto1(self, buffer: bytearray, /) -> int:
        data = self.read1(len(buffer))
        buffer[: len(data)] = data
        return len(data)


# -- the raw file --------------------------------------------------------------------------


def _open_path(path: str, flags: int, closefd: bool) -> tuple[int, int]:
    """The descriptor, and what sys_look says of it"""
    if not closefd:
        raise ValueError("Cannot use closefd=False with file name")
    name = encode_path(path)
    fd = lib.sys_open(name, flags)
    while fd == EINTR:
        check_signals()
        fd = lib.sys_open(name, flags)
    if fd < 0:
        raise path_error(fd, path)
    r = lib.sys_look(fd)
    if r < 0:
        lib.sys_close(fd)
        raise path_error(r, path)
    return fd, r


# What a class below FileIO gives as its file where it reads and writes by calls of its own (_socket_io's SocketIO):
# there is no descriptor.
_NO_DESCRIPTOR: Final = -0x534E4B


def _checked_descriptor(fd: int) -> tuple[int, int]:
    if fd == _NO_DESCRIPTOR:
        return -1, 1
    if fd < 0:
        raise ValueError("negative file descriptor")
    r = lib.sys_look(fd)
    if r < 0:
        raise os_error(r)
    return fd, r


def _name_of(file: str | PathLike | int) -> str | int:
    if isinstance(file, int):
        return file
    return fspath(file)


class FileIO(RawIOBase):
    """Open a file.

    The mode can be 'r' (default), 'w', 'x' or 'a' for reading,
    writing, exclusive creation or appending.  The file will be created if it
    doesn't exist when opened for writing or appending; it will be truncated
    when opened for writing.  A FileExistsError will be raised if it already
    exists when opened for creating. Opening a file for creating implies
    writing so this mode behaves in a similar way to 'w'.Add a '+' to the mode
    to allow simultaneous reading and writing.
    """

    def __init__(self, file: str | PathLike | int, mode: str = "r", closefd: bool = True) -> None:
        super().__init__()
        self._closed = True
        name = _name_of(file)
        self._name = name
        self.closefd = closefd
        kinds = 0
        plus = 0
        flags = 0
        for c in mode:
            if c == "r":
                kinds += 1
                flags |= _READ
            elif c == "w":
                kinds += 1
                flags |= _WRITE | _CREATE | _TRUNC
            elif c == "x":
                kinds += 1
                flags |= _WRITE | _CREATE | _EXCL
            elif c == "a":
                kinds += 1
                flags |= _WRITE | _CREATE | _APPEND
            elif c == "+":
                plus += 1
                flags |= _READ | _WRITE
            elif c != "b":
                raise ValueError("invalid mode: " + mode)
        if kinds != 1 or plus > 1:
            raise ValueError("Must have exactly one of create/read/write/append mode and at most one plus")
        self._flags = flags
        self._seekable = -1
        fd, looked = _open_path(name, flags, closefd) if isinstance(name, str) else _checked_descriptor(name)
        # a pipe or a terminal: a read of it waits, and a Ctrl+C ends the wait
        self._waits = 1 if looked == 0 else 0
        # how much is left to read of a file on a disk, as far as it is known here (-1: it is asked for). A guess:
        # another may write to the file or move its position, and then a read gives less, or the next one the rest
        self._left = looked - 1 if isinstance(name, str) and flags == _READ else -1
        self._file = ffi.gc(lib.file_new(fd, 1 if closefd else 0, self._waits), lib.file_free)
        if lib.file_crowded():
            # many are open: those the program let go of are closed by a collection, before the
            # system has no descriptor left (CPython closed them at their last reference)
            _request_collection()
        self._fd = fd
        self._closed = False
        if flags & _APPEND:
            # For consistent behaviour, we explicitly seek to the
            # end of file (otherwise, it might be done only on the
            # first write()).
            lib.sys_seek(fd, 0, 2)

    def write_only(self) -> None:
        """tempfile's: a file opened to be read and written (a BufferedRandom's) that the program writes alone."""
        self._flags &= ~_READ

    def shown_name(self) -> str:
        name = self._name
        return repr(name) if isinstance(name, str) else repr(name)

    @property
    def name(self) -> str:
        """The path it was opened by."""
        name = self._name
        if isinstance(name, str):
            return name
        # typeshed's type is the path's; CPython gives the descriptor
        raise TypeError("the name of a file opened by its descriptor is an int, not a str: read fileno()")

    def _check_closed(self) -> None:
        if self._closed:
            raise ValueError("I/O operation on closed file")

    def __enter__(self) -> "FileIO":
        self._check_closed()
        return self

    @property
    def mode(self) -> str:
        """String giving the file mode"""
        f = self._flags
        if f & _EXCL:
            return "xb+" if f & _READ else "xb"
        if f & _APPEND:
            return "ab+" if f & _READ else "ab"
        if f & _READ:
            return "rb+" if f & _WRITE else "rb"
        return "wb"

    def __repr__(self) -> str:
        if self._closed:
            return "<_io.FileIO [closed]>"
        return f"<_io.FileIO name={self.shown_name()} mode={self.mode!r} closefd={self.closefd}>"

    def fileno(self) -> int:
        """Return the underlying file descriptor (an integer)."""
        self._check_closed()
        return self._fd

    def isatty(self) -> bool:
        """True if the file is connected to a TTY device."""
        self._check_closed()
        return lib.sys_isatty(self._fd) != 0

    def readable(self) -> bool:
        """True if file was opened in a read mode."""
        self._check_closed()
        return self._flags & _READ != 0

    def writable(self) -> bool:
        """True if file was opened in a write mode."""
        self._check_closed()
        return self._flags & _WRITE != 0

    def seekable(self) -> bool:
        """True if file supports random-access."""
        self._check_closed()
        if self._seekable < 0:
            found = 1 if lib.sys_seek(self._fd, 0, 1) >= 0 else 0
            self._check_closed()   # (another thread may have closed it before the question)
            self._seekable = found
        return self._seekable == 1

    def seek(self, offset: int, whence: int = 0, /) -> int:
        """Move to new file position and return the file position.

        Argument offset is a byte count.  Optional argument whence defaults to
        SEEK_SET or 0 (offset from start of file, offset should be >= 0); other values
        are SEEK_CUR or 1 (move relative to current position, positive or negative),
        and SEEK_END or 2 (move relative to end of file, usually negative, although
        many platforms allow seeking beyond the end of a file).

        Note that not all file objects are seekable.
        """
        self._check_closed()
        if offset != 0 or whence != 1:
            self._left = -1
        r = lib.sys_seek(self._fd, offset, whence)
        if r < 0:
            raise os_error(r)
        return r

    def tell(self) -> int:
        """Current file position.

        Can raise OSError for non seekable files.
        """
        return self.seek(0, 1)

    def truncate(self, size: int | None = None, /) -> int:
        """Truncate the file to at most size bytes and return the truncated size.

        Size defaults to the current file position, as returned by tell().
        The current file position is changed to the value of size.
        """
        self._check_closed()
        if not self._flags & _WRITE:
            raise UnsupportedOperation("File not open for writing")
        n = self.tell() if size is None else size
        r = lib.sys_truncate(self._fd, n)
        while r == EINTR:
            check_signals()
            r = lib.sys_truncate(self._fd, n)
        if r < 0:
            raise os_error(r)
        return n

    def _take(self, n: int) -> bytes:
        """One read of the system's, of up to n bytes."""
        if n >= 16384 and self._waits == 0:
            left = self._size_left()
            if left >= 16384:
                return self._once(min(n, left))   # (all there is, so that nothing is copied)
            n = min(n, 262144)
        r = lib.sys_read(self._fd, n, self._waits)
        while r == EINTR:
            check_signals()
            r = lib.sys_read(self._fd, n, self._waits)
        if r < 0:
            raise os_error(r)
        if self._waits != 0:
            check_signals()   # (one that came with the last bytes)
        self._gave(r)
        return ffi.buffer(lib.sys_data(), r)[:]

    def _size_left(self) -> int:
        if self._left < 0:
            self._left = lib.sys_size_left(self._fd)
        return self._left

    def _gave(self, n: int) -> None:
        """A read gave n bytes."""
        if self._left >= 0:
            self._left = max(self._left - n, 0)

    def _once(self, n: int) -> bytes:
        """The same of a file on a disk, read where the bytes stay."""
        data = _room(n)
        r = lib.sys_read_to(self._fd, data, 0, n)
        while r == EINTR:
            check_signals()
            r = lib.sys_read_to(self._fd, data, 0, n)
        if r < 0:
            raise os_error(r)
        self._gave(r)
        return data if r == n else data[:r]

    def _take_into(self, buffer: bytearray) -> int:
        """The same into a bytearray, from its start: how many bytes."""
        n = len(buffer)
        r = lib.sys_read(self._fd, n, self._waits)
        while r == EINTR:
            check_signals()
            r = lib.sys_read(self._fd, n, self._waits)
        if r < 0:
            raise os_error(r)
        if self._waits != 0:
            check_signals()
        self._gave(r)
        ffi.memmove(buffer, lib.sys_data(), r)
        return r

    def _whole(self, n: int) -> bytes:
        """The next n bytes of a file on a disk, or what there is, read where they stay."""
        data = _room(n)
        at = 0
        while at < n:
            r = lib.sys_read_to(self._fd, data, at, n - at)
            if r == EINTR:
                check_signals()
                continue
            if r < 0:
                raise os_error(r)
            if r == 0:
                return data[:at]
            at += r
            self._gave(r)
        return data

    def read(self, size: int | None = -1, /) -> bytes:
        """Read at most size bytes, returned as bytes.

        If size is less than 0, read all bytes in the file making
        multiple read calls. See ``FileIO.readall``.

        Attempts to make only one system call, retrying only per
        PEP 475 (EINTR). This means less data may be returned than
        requested.
        """
        self._check_closed()
        if not self._flags & _READ:
            raise UnsupportedOperation("File not open for reading")
        if size is None or size < 0:
            return self.readall()
        if size > self._left >= 16384:   # (the file may have grown since, or its place been moved by another holder of the descriptor)
            self._left = -1
        return self._take(size)

    def readall(self) -> bytes:
        """Read all data from the file, returned as bytes.

        Reads until either there is an error or read() returns size 0
        (indicates EOF). If the file is already at EOF, returns an
        empty bytes object.
        """
        self._check_closed()
        if not self._flags & _READ:
            raise UnsupportedOperation("File not open for reading")
        if self._waits != 0:
            return self._all_that_comes()
        left = self._size_left()
        first = self._whole(left) if left >= 262144 and self._waits == 0 else self._take(left + 1)
        if not first:
            return first
        n = max(len(first), 65536)
        more = self._take(65536)
        if not more:
            return first
        parts = [first, more]
        while more:
            more = self._take(n)
            parts.append(more)
            n = min(2 * n, 1 << 26)
        return b"".join(parts)

    def _all_that_comes(self) -> bytes:
        """What a pipe gives until its end, gathered in C's buffer."""
        n = 0
        while True:
            r = lib.sys_read_on(self._fd, n, self._waits)
            if r > 0:
                n += r
            elif r == 0:
                check_signals()
                return ffi.buffer(lib.sys_data(), n)[:] if n > 0 else b""
            elif r == EINTR:
                check_signals()
            else:
                raise os_error(r)

    def readinto(self, buffer: bytearray, /) -> int:
        """Same as RawIOBase.readinto()."""
        self._check_closed()
        if not self._flags & _READ:
            raise UnsupportedOperation("File not open for reading")
        return self._take_into(buffer)

    def write(self, data: bytes, /) -> int:
        """Write buffer b to file, return number of bytes written.

        Only makes one system call, so not all of the data may be written.
        The number of bytes actually written is returned.
        """
        self._check_closed()
        if not self._flags & _WRITE:
            raise UnsupportedOperation("File not open for writing")
        r = lib.file_write(self._file, data, 0, len(data))
        while r == EINTR:
            check_signals()
            r = lib.file_write(self._file, data, 0, len(data))
        if r < 0:
            raise os_error(r)
        if r < len(data):
            check_signals()   # (interrupted after some of them)
        return r

    def close(self) -> None:
        """Close the file.

        A closed file cannot be used for further I/O operations.  close() may be
        called more than once without error.
        """
        self._end(False)

    def _end(self, drain: bool) -> None:
        """Closed; drain: what waits written first, by whichever thread it came."""
        if not self._closed:
            self._closed = True
            r = lib.file_close(self._file, 1 if drain else 0)
            while r == EINTR and drain:
                try:
                    check_signals()
                except BaseException:
                    lib.file_close(self._file, 0)
                    raise
                r = lib.file_close(self._file, 1)
            if r < 0:
                raise os_error(r)

    # the bytes that wait to be written, which the buffered classes put in the record

    def _start_buffer(self, size: int) -> None:
        r = lib.file_buffer(self._file, size)
        if r < 0:
            raise MemoryError()

    def _pending(self) -> int:
        return lib.file_pending(self._file)

    def _put(self, data: bytes) -> None:
        n = len(data)
        if lib.file_put_now(self._file, data, n):
            return
        at = 0
        while at < n:
            r = lib.file_put(self._file, data, at, n - at)
            if r >= 0:
                at += r
                if at < n:
                    check_signals()   # (interrupted after some of them)
            elif r == EINTR:
                check_signals()
            elif self._closed:
                raise ValueError("write to closed file")   # (by another thread)
            else:
                raise os_error(r)

    def _flush_pending(self) -> None:
        r = lib.file_flush(self._file)
        while r == EINTR:
            check_signals()
            r = lib.file_flush(self._file)
        if r < 0:
            raise os_error(r)


# -- the buffered files ---------------------------------------------------------------------


class BufferedFile(BufferedIOBase):
    """BufferedReader, BufferedWriter and BufferedRandom. The bytes written wait in the raw file's record, where
    a finalizer finds them. A reader's _data[_pos:] is what was read ahead of the file's position, and _at that
    position, -1 where it is not known. A BufferedRandom has both in the record's one buffer."""

    def __init__(self, raw: FileIO, buffer_size: int) -> None:
        super().__init__()
        if buffer_size <= 0:
            raise ValueError("buffer size must be strictly positive")
        self.raw = raw
        self._size = buffer_size
        self._data = b""
        self._pos = 0
        self._at = -1

    @property
    def closed(self) -> bool:
        return self.raw._closed

    @property
    def name(self) -> str:
        return self.raw.name

    @property
    def mode(self) -> str:
        return self.raw.mode

    def _shown(self, kind: str) -> str:
        return f"<_io.{kind} name={self.raw.shown_name()}>"

    def fileno(self) -> int:
        return self.raw.fileno()

    def isatty(self) -> bool:
        return self.raw.isatty()

    def readable(self) -> bool:
        return self.raw.readable()

    def writable(self) -> bool:
        return self.raw.writable()

    def seekable(self) -> bool:
        return self.raw.seekable()

    def flush(self) -> None:
        if self.raw._closed:
            raise ValueError("flush of closed file")
        self._settle()

    def _settle(self) -> None:
        """What waits to be written to the system."""

    def close(self) -> None:
        if not self.raw._closed:
            flushed = False
            try:
                self.flush()
                flushed = True
            finally:
                self._shut(flushed)

    def _shut(self, flushed: bool) -> None:
        """The raw file closed, no operation of another thread's under way: what came since the flush is written."""
        self._enter()
        try:
            self.raw._end(flushed)
        finally:
            self._end_buffer()
            _leave(self)

    def _end_buffer(self) -> None:
        """_drop() of a file closed. _data was read for this file alone, and a slice of it is a copy, so nothing else has it."""
        data = self._data
        self._drop()
        _give_back(data)

    def _drop(self) -> None:
        self._data = b""
        self._pos = 0

    def _enter_open(self, what: str) -> None:
        """_enter() of a file that is open: another thread may have closed it meanwhile."""
        self._enter()
        if self.raw._closed:
            _leave(self)
            raise ValueError(f"{what} {'to' if what == 'write' else 'of'} closed file")

    def readinto(self, buffer: bytearray, /) -> int:
        data = self.read(len(buffer))
        buffer[: len(data)] = data
        return len(data)


class BufferedReader(BufferedFile):
    """Create a new buffered reader using the given readable raw IO object."""

    def __init__(self, raw: FileIO, buffer_size: int = 131072) -> None:
        super().__init__(raw, buffer_size)
        if not raw.readable():
            raise UnsupportedOperation("File or stream is not readable.")

    def __enter__(self) -> "BufferedReader":
        self._check_closed()
        return self

    def __repr__(self) -> str:
        return self._shown("BufferedReader")

    def _own_repr(self) -> str:
        return repr(self)

    def writable(self) -> bool:
        return False

    def __iter__(self) -> Iterator[bytes]:
        self._check_closed()
        while True:
            # (readline() in place, for a line that was read ahead)
            line = b""
            if _claim_now(self):
                end = self._data.find(b"\n", self._pos) + 1
                if end > 0:
                    line = self._data[self._pos : end]
                    self._pos = end
                _leave_now(self)
            if not line:
                line = self.readline()
                if not line:
                    return
            yield line

    # (the methods below that _enter() is not in run under it)

    def _took(self, n: int) -> None:
        """The raw file gave n bytes."""
        if self._at >= 0:
            self._at += n

    def _fill(self) -> bool:
        """More bytes ahead, after the ones there; False at the end of the file."""
        more = self.raw._take(self._size)
        if not more:
            return False
        self._took(len(more))
        self._data = self._data[self._pos :] + more if self._pos < len(self._data) else more
        self._pos = 0
        return True

    def _next(self, n: int) -> bytes:
        """Up to n of the bytes read ahead."""
        out = self._data[self._pos : self._pos + n]
        self._pos += len(out)
        return out

    def _some(self, n: int) -> bytes:
        """The next n bytes, or what there is before the end; all of them where n is less than 0."""
        have = len(self._data) - self._pos
        if 0 <= n <= have:
            return self._next(n)
        if n >= 0 and n - have < self._size:
            while n > len(self._data) - self._pos and self._fill():
                pass
            return self._next(n)
        ahead = self._data[self._pos :]
        self._drop()
        if n < 0:
            rest = self.raw.readall()
            self._took(len(rest))
            return ahead + rest if ahead else rest
        # more than the buffer holds comes straight from the system, all of it (CPython leaves what is past
        # a multiple of the buffer's size to the buffer, which the next read1() or peek() shows)
        parts: list[bytes] = [ahead] if ahead else []
        while have < n:
            more = self.raw._take(n - have)
            if not more:
                break
            self._took(len(more))
            if len(more) == n:
                return more
            parts.append(more)
            have += len(more)
        return b"".join(parts)

    def read(self, size: int | None = -1, /) -> bytes:
        """Read and return up to n bytes.

        If the size argument is omitted, None, or negative, read and
        return all data until EOF.

        If the size argument is positive, and the underlying raw stream is
        not 'interactive', multiple raw reads may be issued to satisfy
        the byte count (unless EOF is reached first).
        However, for interactive raw streams (as well as sockets and pipes),
        at most one raw read will be issued, and a short result does not
        imply that EOF is imminent.

        Return an empty bytes object on EOF.
        """
        if self.raw._closed:
            raise ValueError("read of closed file")
        n = -1 if size is None else size
        if n < -1:
            raise ValueError("read length must be non-negative or -1")
        if n >= 0 and _claim_now(self):
            if n <= len(self._data) - self._pos:
                out = self._data[self._pos : self._pos + n]
                self._pos += n
                _leave_now(self)
                return out
            _leave_now(self)
        self._enter_open("read")
        try:
            return self._some(n)
        finally:
            _leave(self)

    def readinto(self, buffer: bytearray, /) -> int:
        if self.raw._closed:
            raise ValueError("readinto of closed file")
        n = len(buffer)
        self._enter_open("readinto")
        try:
            got = 0
            if n >= 16384 and self._pos == len(self._data):
                self._drop()
                got = self.raw._take_into(buffer)
                self._took(got)
                if got == n or got == 0:
                    return got
            if got == 0 and n <= len(self._data) - self._pos:   # (from what was read ahead, with no bytes between)
                _put(buffer, self._data, self._pos, n)
                self._pos += n
                return n
            data = self._some(n - got)
            buffer[got : got + len(data)] = data
            return got + len(data)
        finally:
            _leave(self)

    def read1(self, size: int | None = -1, /) -> bytes:
        """Read and return up to size bytes, with at most one read() call to the underlying raw stream."""
        if self.raw._closed:
            raise ValueError("read of closed file")
        n = self._size if size is None or size < 0 else size
        if n == 0:
            return b""
        self._enter_open("read")
        try:
            if self._pos >= len(self._data):
                more = self.raw._take(n)
                self._took(len(more))
                return more
            return self._next(n)
        finally:
            _leave(self)

    def _piece(self, n: int) -> bytes:
        if self.raw._closed:
            raise ValueError("read of closed file")
        self._enter_open("read")
        try:
            if self._pos >= len(self._data):
                if self._size % n != 0:   # (one that holds no whole pieces: as read1())
                    more = self.raw._take(n)
                    self._took(len(more))
                    return more
                self._fill()
            return self._next(n)
        finally:
            _leave(self)

    def peek(self, size: int = 0, /) -> bytes:
        """Return bytes from the stream without advancing the position."""
        if self.raw._closed:
            raise ValueError("peek of closed file")
        self._enter_open("peek")
        try:
            if self._pos >= len(self._data):
                self._fill()
            return self._data[self._pos :]
        finally:
            _leave(self)

    def readline(self, size: int | None = -1, /) -> bytes:
        if self.raw._closed:
            raise ValueError("readline of closed file")
        limit = -1 if size is None else size
        if limit < 0 and _claim_now(self):
            end = self._data.find(b"\n", self._pos) + 1
            if end > 0:
                line = self._data[self._pos : end]
                self._pos = end
                _leave_now(self)
                return line
            _leave_now(self)
        self._enter_open("readline")
        try:
            return self._long_line(limit)
        finally:
            _leave(self)

    def _long_line(self, limit: int) -> bytes:
        """The next line, or limit bytes of it."""
        parts: list[bytes] = []
        left = limit
        while True:
            end = self._data.find(b"\n", self._pos) + 1
            stop = end if end > 0 else len(self._data)
            if limit >= 0:
                stop = min(stop, self._pos + left)
            part = self._data[self._pos : stop]
            self._pos = stop
            left -= len(part)
            parts.append(part)
            if (end > 0 and stop == end) or (limit >= 0 and left == 0) or not self._fill():
                return b"".join(parts) if len(parts) > 1 else part

    def seek(self, offset: int, whence: int = 0, /) -> int:
        if self.raw._closed:
            raise ValueError("seek of closed file")
        if whence < 0 or whence > 2:
            raise ValueError(f"whence value {whence} unsupported")
        self._enter_open("seek")
        try:
            if not self.raw.seekable():
                raise UnsupportedOperation("File or stream is not seekable.")
            ahead = len(self._data) - self._pos
            if ahead > 0 and whence != 2:
                # inside what was read ahead: nothing to read again
                if self._at < 0:
                    self._at = self.raw.seek(0, 1)
                here = self._at - ahead
                move = offset - here if whence == 0 else offset
                if -self._pos <= move <= ahead:
                    self._pos += move
                    return here + move
            if whence == 1:
                offset -= ahead
            self._at = self.raw.seek(offset, whence)
            self._drop()
            return self._at
        finally:
            _leave(self)

    def tell(self) -> int:
        self._enter()
        try:
            self._at = self.raw.seek(0, 1)
            return self._at - (len(self._data) - self._pos)
        finally:
            _leave(self)

    def truncate(self, size: int | None = None, /) -> int:
        self._check_closed()
        raise UnsupportedOperation("truncate")


class BufferedWriter(BufferedFile):
    """A buffer for a writeable sequential RawIO object.

    The constructor creates a BufferedWriter for the given writeable raw
    stream. If the buffer_size is not given, it defaults to
    DEFAULT_BUFFER_SIZE.
    """

    def __init__(self, raw: FileIO, buffer_size: int = 131072) -> None:
        super().__init__(raw, buffer_size)
        if not raw.writable():
            raise UnsupportedOperation("File or stream is not writable.")
        raw._start_buffer(buffer_size)

    def __enter__(self) -> "BufferedWriter":
        self._check_closed()
        return self

    def __repr__(self) -> str:
        return self._shown("BufferedWriter")

    def readable(self) -> bool:
        return False

    def _settle(self) -> None:
        if self.raw._pending() > 0:
            self.raw._flush_pending()

    def write(self, data: bytes, /) -> int:
        """Write buffer b to the IO stream.

        Return the number of bytes written, which is always
        the length of b in bytes.
        """
        if self.raw._closed:
            raise ValueError("write to closed file")
        self.raw._put(data)
        return len(data)

    def seek(self, offset: int, whence: int = 0, /) -> int:
        if self.raw._closed:
            raise ValueError("seek of closed file")
        if whence < 0 or whence > 2:
            raise ValueError(f"whence value {whence} unsupported")
        if not self.raw.seekable():
            raise UnsupportedOperation("File or stream is not seekable.")
        self._settle()
        return self.raw.seek(offset, whence)

    def tell(self) -> int:
        return self.raw.seek(0, 1) + self.raw._pending()

    def truncate(self, size: int | None = None, /) -> int:
        if self.raw._closed:
            raise ValueError("truncate of closed file")
        self._settle()
        return self.raw.truncate(size)


class BufferedRandom(BufferedFile):
    """A buffered interface to random access streams.

    The constructor creates a reader and writer for a seekable stream,
    raw, given in the first argument. If the buffer_size is omitted it
    defaults to DEFAULT_BUFFER_SIZE.
    """

    def __init__(self, raw: FileIO, buffer_size: int = 131072) -> None:
        super().__init__(raw, buffer_size)
        if not raw.seekable():
            raise UnsupportedOperation("File or stream is not seekable.")
        if not raw.readable():
            raise UnsupportedOperation("File or stream is not readable.")
        if not raw.writable():
            raise UnsupportedOperation("File or stream is not writable.")
        if lib.random_buffer(raw._file, buffer_size) < 0:
            raise MemoryError()

    def __enter__(self) -> "BufferedRandom":
        self._check_closed()
        return self

    def __repr__(self) -> str:
        return self._shown("BufferedRandom")

    def _own_repr(self) -> str:
        return repr(self)

    def __iter__(self) -> Iterator[bytes]:
        self._check_closed()
        while True:
            line = self.readline()
            if not line:
                return
            yield line

    def flush(self) -> None:
        if self.raw._closed:
            raise ValueError("flush of closed file")
        self._enter_open("flush")
        try:
            self._rest(0)
        finally:
            _leave(self)

    # (the methods below that _enter() is not in run under it)

    def _rest(self, apart: int) -> None:
        """What waits written, nothing read ahead; apart: the raw file is used by itself next."""
        r = lib.random_settle(self.raw._file, apart)
        while r == EINTR:
            check_signals()
            r = lib.random_settle(self.raw._file, apart)
        if r < 0:
            raise os_error(r)

    def _fill(self) -> bool:
        """The buffer read anew, once what was there is read; False at the end of the file."""
        r = lib.random_fill(self.raw._file)
        while r == EINTR:
            check_signals()
            r = lib.random_fill(self.raw._file)
        if r < 0:
            raise os_error(r)
        return r > 0

    def _next(self, n: int) -> bytes:
        """The next n of the bytes there."""
        return ffi.buffer(lib.random_take(self.raw._file, n), n)[:] if n > 0 else b""

    def _some(self, n: int, unit: int) -> bytes:
        """The next n bytes, or what there is before the end; all of them where n is less than 0. More than
        the buffer holds comes straight from the system, a multiple of unit (CPython's read() leaves the
        rest to the buffer, its readinto() does not)."""
        ahead = lib.random_ahead(self.raw._file)
        if 0 <= n <= ahead:
            return self._next(n)
        parts = [self._next(ahead)]
        have = ahead
        if n < 0:
            self._rest(1)
            parts.append(self.raw.readall())
            return b"".join(parts)
        if n - have >= self._size:
            self._rest(1)
            while n - have >= max(unit, self._size):
                more = self.raw._take((n - have) // unit * unit)
                if not more:
                    return b"".join(parts)
                parts.append(more)
                have += len(more)
        while have < n and self._fill():
            more = self._next(min(n - have, lib.random_ahead(self.raw._file)))
            parts.append(more)
            have += len(more)
        return b"".join(parts)

    def read(self, size: int | None = -1, /) -> bytes:
        """Read and return up to n bytes."""
        if self.raw._closed:
            raise ValueError("read of closed file")
        n = -1 if size is None else size
        if n < -1:
            raise ValueError("read length must be non-negative or -1")
        if n >= 0 and _claim_now(self):
            if n <= lib.random_ahead(self.raw._file):
                out = self._next(n)
                _leave_now(self)
                return out
            _leave_now(self)
        self._enter_open("read")
        try:
            return self._some(n, self._size)
        finally:
            _leave(self)

    def readinto(self, buffer: bytearray, /) -> int:
        if self.raw._closed:
            raise ValueError("readinto of closed file")
        self._enter_open("readinto")
        try:
            if lib.random_ahead(self.raw._file) == 0:
                self._rest(0)   # (for a buffer of no length too)
            data = self._some(len(buffer), 1)
            buffer[: len(data)] = data
            return len(data)
        finally:
            _leave(self)

    def read1(self, size: int | None = -1, /) -> bytes:
        """Read and return up to size bytes, with at most one read() call to the underlying raw stream."""
        if self.raw._closed:
            raise ValueError("read of closed file")
        n = self._size if size is None or size < 0 else size
        if n == 0:
            return b""
        self._enter_open("read")
        try:
            ahead = lib.random_ahead(self.raw._file)
            if ahead == 0:
                self._rest(1)
                return self.raw._take(n)
            return self._next(min(n, ahead))
        finally:
            _leave(self)

    def peek(self, size: int = 0, /) -> bytes:
        """Return bytes from the stream without advancing the position."""
        if self.raw._closed:
            raise ValueError("peek of closed file")
        self._enter_open("peek")
        try:
            self._rest(0)   # (as CPython: what is ahead is read again)
            self._fill()
            n = lib.random_ahead(self.raw._file)
            there = self._next(n)
            lib.random_take(self.raw._file, -n)
            return there
        finally:
            _leave(self)

    def readline(self, size: int | None = -1, /) -> bytes:
        if self.raw._closed:
            raise ValueError("readline of closed file")
        limit = -1 if size is None else size
        if limit < 0 and _claim_now(self):
            end = lib.random_line(self.raw._file)
            if end > 0:
                line = self._next(end)
                _leave_now(self)
                return line
            _leave_now(self)
        self._enter_open("readline")
        try:
            end = lib.random_line(self.raw._file)
            parts: list[bytes] = []
            left = limit
            while True:
                stop = end if end > 0 else lib.random_ahead(self.raw._file)
                if limit >= 0:
                    stop = min(stop, left)
                parts.append(self._next(stop))
                left -= stop
                if (end > 0 and stop == end) or (limit >= 0 and left == 0) or not self._fill():
                    return b"".join(parts)
                end = lib.random_line(self.raw._file)
        finally:
            _leave(self)

    def write(self, data: bytes, /) -> int:
        """Write buffer b to the IO stream."""
        if self.raw._closed:
            raise ValueError("write to closed file")
        n = len(data)
        if _claim_now(self):
            done = lib.random_put_now(self.raw._file, data, n)
            _leave_now(self)
            if done:
                return n
        self._enter_open("write")
        try:
            at = 0
            while at < n:
                r = lib.random_put(self.raw._file, data, at, n - at)
                if r >= 0:
                    at += r
                    if at < n:
                        check_signals()
                elif r == EINTR:
                    check_signals()
                else:
                    raise os_error(r)
            return n
        finally:
            _leave(self)

    def seek(self, offset: int, whence: int = 0, /) -> int:
        if self.raw._closed:
            raise ValueError("seek of closed file")
        if whence < 0 or whence > 2:
            raise ValueError(f"whence value {whence} unsupported")
        if _claim_now(self):
            r = lib.random_near(self.raw._file, offset, whence)
            _leave_now(self)
            if r >= 0:
                return r
        self._enter_open("seek")
        try:
            r = lib.random_near(self.raw._file, offset, whence)
            if r >= 0:
                return r
            r = lib.random_seek(self.raw._file, offset, whence)
            while r == EINTR:
                check_signals()
                r = lib.random_seek(self.raw._file, offset, whence)
            if r < 0:
                raise os_error(r)
            return r
        finally:
            _leave(self)

    def tell(self) -> int:
        self._check_closed()
        self._enter()
        try:
            r = lib.random_tell(self.raw._file)
            if r < 0:
                raise os_error(r)
            return r
        finally:
            _leave(self)

    def truncate(self, size: int | None = None, /) -> int:
        if self.raw._closed:
            raise ValueError("truncate of closed file")
        self._enter_open("truncate")
        try:
            self._rest(1)
            return self.raw.truncate(size)
        finally:
            _leave(self)


# -- in memory -------------------------------------------------------------------------------


class BytesIO(BufferedIOBase):
    """Buffered I/O implementation using an in-memory bytes buffer."""

    def __init__(self, initial_bytes: bytes = b"") -> None:
        super().__init__()
        self._bytes = bytearray(initial_bytes)
        self._pos = 0

    def __enter__(self) -> "BytesIO":
        self._check()
        return self

    def _check(self) -> None:
        if self._closed:
            raise ValueError("I/O operation on closed file.")

    def readlines(self, hint: int | None = -1, /) -> list[bytes]:
        # (CPython's stops where the lines are as long as the hint, the other files' where they are longer)
        if hint is None or hint <= 0:
            return super().readlines()
        if hint > 1:
            return super().readlines(hint - 1)
        line = self.readline()
        return [line] if line else []

    def close(self) -> None:
        """Disable all I/O operations."""
        self._closed = True
        self._bytes = bytearray()

    def flush(self) -> None:
        """Does nothing."""
        self._check()

    def readable(self) -> bool:
        """Returns True if the IO object can be read."""
        self._check()
        return True

    def writable(self) -> bool:
        """Returns True if the IO object can be written."""
        self._check()
        return True

    def seekable(self) -> bool:
        """Returns True if the IO object can be seeked."""
        self._check()
        return True

    def getvalue(self) -> bytes:
        """Retrieve the entire contents of the BytesIO object."""
        self._check()
        return bytes(self._bytes)

    def read(self, size: int | None = -1, /) -> bytes:
        """Read at most size bytes, returned as a bytes object.

        If the size argument is negative, read until EOF is reached.
        Return an empty bytes object at EOF.
        """
        self._check()
        n = len(self._bytes)
        end = n if size is None or size < 0 else min(n, self._pos + size)
        if self._pos >= end:
            return b""
        out = bytes(self._bytes[self._pos : end])
        self._pos = end
        return out

    def read1(self, size: int | None = -1, /) -> bytes:
        """Read at most size bytes, returned as a bytes object."""
        return self.read(size)

    def readline(self, size: int | None = -1, /) -> bytes:
        """Next line from the file, as a bytes object.

        Retain newline.  A non-negative size argument limits the maximum
        number of bytes to return (an incomplete line may be returned then).
        Return an empty bytes object at EOF.
        """
        self._check()
        n = len(self._bytes)
        if self._pos >= n:
            return b""
        end = self._bytes.find(b"\n", self._pos) + 1
        if end == 0:
            end = n
        if size is not None and size >= 0:
            end = min(end, self._pos + size)
        out = bytes(self._bytes[self._pos : end])
        self._pos = end
        return out

    def write(self, data: bytes, /) -> int:
        """Write bytes to file.

        Return the number of bytes written.
        """
        self._check()
        n = len(data)
        if n == 0:
            return 0
        size = len(self._bytes)
        if self._pos > size:
            self._bytes += bytes(self._pos - size)
        if self._pos >= size:
            self._bytes += data
        else:
            self._bytes[self._pos : self._pos + n] = data
        self._pos += n
        return n

    def seek(self, offset: int, whence: int = 0, /) -> int:
        """Change stream position.

        Seek to byte offset pos relative to position indicated by whence:
             0  Start of stream (the default).  pos should be >= 0;
             1  Current position - pos may be negative;
             2  End of stream - pos usually negative.
        Returns the new absolute position.
        """
        self._check()
        if whence == 0:
            if offset < 0:
                raise ValueError(f"negative seek value {offset}")
            self._pos = offset
        elif whence == 1:
            self._pos = max(0, self._pos + offset)
        elif whence == 2:
            self._pos = max(0, len(self._bytes) + offset)
        else:
            raise ValueError(f"invalid whence ({whence}, should be 0, 1 or 2)")
        return self._pos

    def tell(self) -> int:
        """Current file position, an integer."""
        self._check()
        return self._pos

    def truncate(self, size: int | None = None, /) -> int:
        """Truncate the file to at most size bytes.

        Size defaults to the current file position, as returned by tell().
        The current file position is unchanged.  Returns the new size.
        """
        self._check()
        n = self._pos if size is None else size
        if n < 0:
            raise ValueError(f"negative size value {n}")
        if n < len(self._bytes):
            del self._bytes[n:]
        return n


# -- text files ------------------------------------------------------------------------------


def _codec_kind(encoding: str) -> int:
    """How a file's text is cut into characters: 0 utf-8, 1 utf-8 with a mark at its start
    (utf-8-sig), 2 a byte a character. A LookupError for an encoding there is none of."""
    if encoding.lower().replace("-", "_").replace(" ", "_") == "utf_8_sig":
        return 1
    # (what é is in it tells the codecs apart; the name is looked up as CPython looks it up)
    return 0 if len("\xe9".encode(encoding, "replace")) == 2 else 2  # snakehead: ignore[cpython-may-diff]


# contextlib.redirect_stdout: what is printed meanwhile, kept by the runtime for the object it goes to until that is used


@cpp("snakehead::open_kept_output", raises=False, allocates=None)
def _open_kept_output() -> int: ...


@cpp("snakehead::close_kept_output", raises=False, allocates=None)
def _close_kept_output(number: int, /) -> None: ...


@cpp("snakehead::take_kept_output", raises=False, allocates="allocates a str")
def _take_kept_output(number: int, /) -> str: ...


@cpp("snakehead::push_output", raises=False, allocates=None)
def _push_output(which: int, to: int, /) -> None:
    """What goes to the output `which` (1 or 2) is kept under the number, or goes to the other output (-1 or -2)."""
    ...


@cpp("snakehead::pop_output", raises=False, allocates=None)
def _pop_output(which: int, to: int, /) -> None: ...


class TextIOBase(IOBase):
    """Base class for text I/O.

    This class provides a character and line based interface to stream
    I/O. There is no readinto method because Python's character strings
    are immutable.
    """

    @property
    def encoding(self) -> str:
        """Encoding of the text stream."""
        raise UnsupportedOperation("encoding")

    @property
    def errors(self) -> str | None:
        """The error setting of the decoder or encoder."""
        return None

    def read(self, size: int | None = -1, /) -> str:
        """Read at most size characters from stream.

        Read from underlying buffer until we have size characters or we hit EOF.
        If size is negative or omitted, read until EOF.
        """
        raise UnsupportedOperation("read")

    def write(self, s: str, /) -> int:
        """Write string s to stream.

        Return the number of characters written
        (which is always equal to the length of the string).
        """
        raise UnsupportedOperation("write")

    def readline(self, size: int = -1, /) -> str:
        """Read until newline or EOF.

        Return an empty string if EOF is hit immediately.
        If size is specified, at most size characters will be read.
        """
        raise UnsupportedOperation("readline")

    def readlines(self, hint: int | None = -1, /) -> list[str]:
        """Return a list of lines from the stream.

        hint can be specified to control the number of lines read: no more
        lines will be read if the total size (in bytes/characters) of all
        lines so far exceeds hint.
        """
        return self._snk_readlines(hint)

    def _snk_readlines(self, hint: int | None) -> list[str]:
        self._check_closed()
        most = -1 if hint is None else hint
        lines: list[str] = []
        n = 0
        while True:
            line = self.readline()
            if not line:
                return lines
            lines.append(line)
            n += len(line)
            if most > 0 and n > most:
                return lines

    def writelines(self, lines: Iterator[str], /) -> None:
        """Write a list of lines to stream.

        Line separators are not added, so it is usual for each of the
        lines provided to have a line separator at the end.
        """
        self._check_closed()
        for line in lines:
            self.write(line)

    def __iter__(self) -> Iterator[str]:
        self._check_closed()
        while True:
            line = self.readline()
            if not line:
                return
            yield line

    def __next__(self) -> str:
        line = self.readline()
        if not line:
            raise StopIteration
        return line

    # The methods the compiler calls on a file without a name (Types.unnamed_file)

    def _snk_then_close_first(self) -> Iterator[str]:
        try:
            line = self.readline()
        finally:
            self.close()
        if line:
            yield line

    def _snk_then_close___next__(self) -> str:
        try:
            return self.__next__()
        finally:
            self.close()

    def _snk_then_close_iterate(self) -> Iterator[str]:
        try:
            while True:
                line = self.readline()
                if not line:
                    return
                yield line
        finally:
            self.close()

    def _snk_then_close_read(self, size: int | None = -1, /) -> str:
        try:
            return self.read(size)
        finally:
            self.close()

    def _snk_then_close_readline(self, size: int = -1, /) -> str:
        try:
            return self.readline(size)
        finally:
            self.close()

    def _snk_then_close_readlines(self, hint: int | None = -1, /) -> list[str]:
        try:
            return self._snk_readlines(hint)  # (a computed setattr() may store another readlines)
        finally:
            self.close()

    def _snk_then_close_write(self, data: str, /) -> int:
        try:
            return self.write(data)
        finally:
            try:
                self.close()
            except OSError as e:
                _ignored(f"<_io.{type(self).__name__}>", e)

    def _snk_then_close_writelines(self, lines: Iterator[str], /) -> None:
        try:
            self.writelines(lines)
        finally:
            try:
                self.close()
            except OSError as e:
                _ignored(f"<_io.{type(self).__name__}>", e)


# The line ends a text was seen to have (TextIOWrapper.newlines)
_LF: Final = 1
_CR: Final = 2
_CRLF: Final = 4


def _line_ends(text: str) -> int:
    crs = text.count("\r")
    if crs == 0:
        return _LF if "\n" in text else 0
    crlfs = text.count("\r\n")
    seen = _CRLF if crlfs > 0 else 0
    if crs > crlfs:
        seen |= _CR
    if text.count("\n") > crlfs:
        seen |= _LF
    return seen


def _shown_line_ends(seen: int) -> str | None:
    found = [end for bit, end in [(_CR, "\r"), (_LF, "\n"), (_CRLF, "\r\n")] if seen & bit]
    if not found:
        return None
    if len(found) > 1:
        # (CPython gives them in a tuple, which a union does not hold yet)
        raise TypeError("newlines: the text has line ends of several kinds, which str | None cannot hold here")
    return found[0]


def _check_newline(newline: str | None) -> None:
    if newline is not None and newline not in ("", "\n", "\r", "\r\n"):
        raise ValueError(f"illegal newline value: {newline}")


class TextIOWrapper(TextIOBase):
    """Character and line based layer over a BufferedIOBase object, buffer.

    encoding gives the name of the encoding that the stream will be
    decoded or encoded with. It defaults to locale.getencoding().

    errors determines the strictness of encoding and decoding (see
    help(codecs.Codec) or the documentation for codecs.register) and
    defaults to "strict".

    newline controls how line endings are handled. It can be None, '',
    '\\n', '\\r', and '\\r\\n'.  It works as follows:

    * On input, if newline is None, universal newlines mode is
      enabled. Lines in the input can end in '\\n', '\\r', or '\\r\\n', and
      these are translated into '\\n' before being returned to the
      caller. If it is '', universal newline mode is enabled, but line
      endings are returned to the caller untranslated. If it has any of
      the other legal values, input lines are only terminated by the given
      string, and the line ending is returned to the caller untranslated.

    * On output, if newline is None, any '\\n' characters written are
      translated to the system default line separator, os.linesep. If
      newline is '' or '\\n', no translation takes place. If newline is any
      of the other legal values, any '\\n' characters written are translated
      to the given string.

    If line_buffering is True, a call to flush is implied when a call to
    write contains a newline character.

    Snakehead: the default encoding is utf-8 on every system.
    """

    # _text[_at:] is decoded and not read yet; _tail, the bytes of a character cut in two by the end
    # of what was read of the buffer, or a "\r" whose "\n" may follow. _raw is the bytes _text was
    # decoded from, for tell().

    def __init__(self, buffer: BufferedIOBase, encoding: str | None = None, errors: str | None = None,
                 newline: str | None = None, line_buffering: bool = False, write_through: bool = False) -> None:
        super().__init__()
        _check_newline(newline)
        self.buffer = buffer
        self._encoding = "utf-8" if encoding is None or encoding == "locale" else encoding
        self._kind = _codec_kind(self._encoding)
        self._codec = "utf-8" if self._kind < 2 else self._encoding
        self._errors = "strict" if errors is None else errors
        self._plain = self._kind == 0 and self._errors == "strict"
        self.line_buffering = line_buffering
        self.write_through = write_through
        self.mode = ""
        # reading: whether "\r" and "\r\n" end lines too, whether they become "\n", what ends a line
        self._universal = newline is None or newline == ""
        self._translate = newline is None
        self._end = "\n" if newline is None or newline == "" else newline
        # writing: what "\n" becomes
        self._written_end = ("\r\n" if lib.sys_is_windows() else "\n") if newline is None else "\n" if newline == "" else newline
        self._text = ""
        self._at = 0
        self._tail = b""
        self._raw = b""
        self._seen = 0
        self._kept = 0
        self._redirects = 0
        self._telling = True
        self._starting = self._kind == 1
        self._mark_due = self._kind == 1 and buffer.writable() and not (buffer.seekable() and buffer.tell() != 0)
        # where write() may put ASCII text into the file's own buffer: utf-8 as it is, by no method of a class of the program's
        self._direct: BufferedWriter | None = None
        if self._plain and self._written_end == "\n" and type(buffer) is BufferedWriter:
            self._direct = buffer

    def __enter__(self) -> "TextIOWrapper":
        self._check_closed()
        return self

    def _check_closed(self) -> None:
        if self.closed:
            raise ValueError("I/O operation on closed file.")
        if self._kept != 0:
            self._take_kept()

    def _snk_redirect(self, which: int, on: bool, /) -> None:
        """contextlib.redirect_stdout (which = 1) or redirect_stderr (2) to this object begins, or ends."""
        buffer = self.buffer
        if isinstance(buffer, _Standard):
            if on:
                _push_output(which, -buffer._which)
            else:
                _pop_output(which, -buffer._which)
            return
        if on:
            self._check_closed()
            if self._kept == 0:
                self._kept = _open_kept_output()
            self._redirects += 1
            _push_output(which, self._kept)
            return
        _pop_output(which, self._kept)
        self._redirects -= 1
        number = self._kept
        if self._redirects == 0:
            self._kept = 0
        text = _take_kept_output(number)
        if self._redirects == 0:
            _close_kept_output(number)
        if text:
            self.write(text)

    def _take_kept(self) -> None:
        number = self._kept
        self._kept = 0
        text = _take_kept_output(number)
        if text:
            self.write(text)
        self._kept = number

    def __repr__(self) -> str:
        buffer = self.buffer
        shown = ""
        if isinstance(buffer, BufferedFile):
            shown = " name=" + buffer.raw.shown_name()
        elif isinstance(buffer, _Standard):
            shown = f" name={buffer.name!r}"
        if self.mode:
            shown += f" mode={self.mode!r}"
        return f"<_io.TextIOWrapper{shown} encoding={self._encoding!r}>"

    def _own_repr(self) -> str:
        return repr(self)

    @property
    def encoding(self) -> str:
        """Encoding of the text stream."""
        return self._encoding

    @property
    def errors(self) -> str | None:
        """The error setting of the decoder or encoder."""
        return self._errors

    @property
    def newlines(self) -> str | None:
        """Line endings translated so far."""
        return _shown_line_ends(self._seen) if self._universal else None

    @property
    def closed(self) -> bool:
        return self.buffer.closed

    @property
    def name(self) -> str:
        buffer = self.buffer
        if isinstance(buffer, BufferedFile):
            return buffer.name
        if isinstance(buffer, _Standard):
            return buffer.name
        raise AttributeError("'_io.BytesIO' object has no attribute 'name'")

    def reconfigure(self, *, line_buffering: bool | None = None, write_through: bool | None = None) -> None:
        """Reconfigure the text stream with new parameters.

        This also does an implicit stream flush.

        Snakehead: the buffering alone.
        """
        self.flush()
        if line_buffering is not None:
            self.line_buffering = line_buffering
            buffer = self.buffer
            if isinstance(buffer, _Standard):   # (print() writes to it past this text layer)
                _output_lines(buffer._which, line_buffering)
        if write_through is not None:
            self.write_through = write_through

    def fileno(self) -> int:
        return self.buffer.fileno()

    def isatty(self) -> bool:
        return self.buffer.isatty()

    def readable(self) -> bool:
        return self.buffer.readable()

    def writable(self) -> bool:
        return self.buffer.writable()

    def seekable(self) -> bool:
        return self.buffer.seekable()

    def flush(self) -> None:
        self._check_closed()
        self._telling = True
        self.buffer.flush()

    def close(self) -> None:
        if not self.buffer.closed:
            self._check_closed()
            self._forget()
            try:
                self.flush()
            finally:
                self.buffer.close()

    # reading

    def _decode(self, data: bytes, final: bool) -> str:
        """The text of the next bytes, what cannot be decoded yet left in _tail; bytes that are no text leave
        _tail as it was."""
        tail = self._tail
        # (a "\r" held back is a character already: an error counts from the bytes after it)
        held = self._universal and tail[:1] == b"\r"
        if tail:
            data = tail[1:] + data if held else tail + data
        tail = b""
        if self._starting:
            if len(data) < 3 and b"\xef\xbb\xbf".startswith(data):
                self._tail = data
                return ""
            self._starting = False
            if data.startswith(b"\xef\xbb\xbf"):
                data = data[3:]
        if not final:
            n = len(data)
            if self._kind < 2:
                n = lib.sys_utf8_whole(data, n)
            if held and n == 0:
                self._tail = b"\r" + data
                return ""
            if n < len(data):
                tail = data[n:]
                data = data[:n]
        if self._plain:
            text = data.decode("utf-8")
        else:
            text = data.decode(self._codec, self._errors)  # snakehead: ignore[cpython-may-diff]
        if held:
            text = "\r" + text
            data = b"\r" + data
        if not final and self._universal and text.endswith("\r"):
            # (off after the decoding: what an error says reads the byte)
            text = text[:-1]
            data = data[:-1]
            tail = b"\r" + tail
        self._raw = data
        self._tail = tail
        if self._universal and self._seen != 7:
            self._seen |= _line_ends(text)
        if self._translate and "\r" in text:
            return text.replace("\r\n", "\n").replace("\r", "\n")
        return text

    def _more(self) -> bool:
        """The next piece of the buffer decoded, in place of the text there; False at the end."""
        while True:
            self._text = ""   # (gone where there is an error, as CPython's)
            self._at = 0
            data = self.buffer._piece(8192)
            self._text = self._decode(data, not data)
            if self._text:
                return True
            if not data:
                return False

    def _start_reading(self) -> None:
        self._check_closed()
        if not self.buffer.readable():
            raise UnsupportedOperation("not readable")

    def read(self, size: int | None = -1, /) -> str:
        self._start_reading()
        if size is not None and size >= 0 and _claim_now(self):
            if size <= len(self._text) - self._at:
                out = self._text[self._at : self._at + size]
                self._at += size
                _leave_now(self)
                return out
            _leave_now(self)
        self._enter()
        try:
            return self._some(size)
        finally:
            _leave(self)

    def _some(self, size: int | None) -> str:
        if size is None or size < 0:
            ahead = self._text[self._at :]
            rest = self._decode(self.buffer.read(), True)
            self._forget()
            return ahead + rest if ahead else rest
        out = self._text[self._at : self._at + size]
        self._at += len(out)
        if len(out) == size:
            return out
        parts = [out]
        left = size - len(out)
        while left > 0 and self._more():
            part = self._text[:left]
            self._at = len(part)
            left -= len(part)
            parts.append(part)
        return "".join(parts)

    def _line_end(self, start: int) -> int:
        """Where the line of _text that start is in ends, after its end; 0 where it goes on."""
        if self._universal and not self._translate:
            end = self._text.find("\n", start) + 1
            cr = self._text.find("\r", start) + 1
            if cr == 0 or 0 < end < cr:
                return end
            return cr + 1 if end == cr + 1 else cr
        i = self._text.find(self._end, start)
        return 0 if i < 0 else i + len(self._end)

    def readline(self, size: int = -1, /) -> str:
        self._start_reading()
        if size < 0 and self._end == "\n" and (self._translate or not self._universal) and _claim_now(self):
            end = self._text.find("\n", self._at) + 1
            if end > 0:
                line = self._text[self._at : end]
                self._at = end
                _leave_now(self)
                return line
            _leave_now(self)
        self._enter()
        try:
            return self._line(size)
        finally:
            _leave(self)

    def _line(self, size: int) -> str:
        if size == 0 and not self._text:
            # (CPython reads ahead for no characters too)
            self._more()
        end = self._line_end(self._at)
        if end > 0 and size < 0:
            line = self._text[self._at : end]
            self._at = end
            return line
        # the line goes on after the text there, or is cut at size characters
        parts: list[str] = []
        n = 0
        while True:
            stop = end if end > 0 else len(self._text)
            if size >= 0:
                stop = min(stop, self._at + size - n)
            if end == 0 and self._end == "\r\n" and (size < 0 or n + stop - self._at < size) and self._text.endswith("\r"):
                # its "\n" may be the next character
                held = self._text[self._at :]
                raw = self._raw[self._bytes_read() :]
                if self._more():
                    self._text = held + self._text
                    self._raw = raw + self._raw
                    end = self._line_end(0)
                    continue
                parts.append(held)
                return "".join(parts)
            part = self._text[self._at : stop]
            self._at = stop
            n += len(part)
            parts.append(part)
            if (end > 0 and stop == end) or n == size or not self._more():
                return "".join(parts)
            end = self._line_end(0)

    def __iter__(self) -> Iterator[str]:
        self._start_reading()
        plain = self._translate or (not self._universal and self._end == "\n")
        while True:
            self._telling = False
            # (readline() in place, for a line that was decoded already)
            line = ""
            if plain and _claim_now(self):
                end = self._text.find("\n", self._at) + 1
                if end > 0:
                    line = self._text[self._at : end]
                    self._at = end
                _leave_now(self)
            if not line:
                line = self.readline()
                if not line:
                    self._telling = True
                    return
            yield line

    def __next__(self) -> str:
        self._telling = False
        line = self.readline()
        if not line:
            self._telling = True
            raise StopIteration
        return line

    def _forget(self) -> None:
        """Drop what was read ahead."""
        self._text = ""
        self._at = 0
        self._tail = b""
        self._raw = b""

    # writing

    def write(self, s: str, /) -> int:
        direct = self._direct
        if direct is not None and direct is self.buffer and self._kept == 0 and not self.line_buffering and not self.write_through:
            chars = _ascii_of(s)
            if chars is not None and lib.file_put_now(direct.raw._file, chars, len(s)):   # (a closed file takes nothing)
                return len(s)
        self._check_closed()
        if not self.buffer.writable():
            raise UnsupportedOperation("not writable")
        text = s
        if self._written_end != "\n" and "\n" in s:
            text = s.replace("\n", self._written_end)
        if self._plain:
            data = text.encode("utf-8")
        else:
            data = text.encode(self._codec, self._errors)  # snakehead: ignore[cpython-may-diff]
            if self._mark_due:
                self._mark_due = False
                data = b"\xef\xbb\xbf" + data
        if self._text or self._tail:
            self._enter()
            self._forget()
            _leave(self)
        self.buffer.write(data)
        if self.write_through or (self.line_buffering and ("\n" in s or "\r" in s)):
            self.buffer.flush()
        return len(s)

    # the position

    def _bytes_read(self) -> int:
        """How many bytes of _raw the first _at characters of _text are."""
        raw = self._raw
        if self._at == 0:
            return 0
        if self._at == len(self._text):
            return len(raw)
        if self._plain and b"\r" not in raw:
            return len(self._text[: self._at].encode("utf-8"))
        # the shortest start of _raw that gives them
        low = 1
        high = len(raw)
        while low < high:
            middle = (low + high) // 2
            if self._characters(raw[:middle]) >= self._at:
                high = middle
            else:
                low = middle + 1
        if self._translate and raw[low - 1] == 13 and low < len(raw) and raw[low] == 10:
            low += 1
        return low

    def _characters(self, data: bytes) -> int:
        n = lib.sys_utf8_whole(data, len(data)) if self._kind < 2 else len(data)
        text = data[:n].decode(self._codec, self._errors)  # snakehead: ignore[cpython-may-diff]
        return len(text) - text.count("\r\n") if self._translate else len(text)

    def tell(self) -> int:
        """Return the stream position as an opaque number.

        The return value of tell() can be given as input to seek(), to restore a
        previous stream position.
        """
        self._check_closed()
        if not self.buffer.seekable():
            raise UnsupportedOperation("underlying stream is not seekable")
        if not self._telling:
            raise OSError("telling position disabled by next() call")
        self.flush()
        self._enter()
        try:
            ahead = len(self._tail)
            if self._text:
                ahead += len(self._raw) - self._bytes_read()
            return self.buffer.tell() - ahead
        finally:
            _leave(self)

    def seek(self, cookie: int, whence: int = 0, /) -> int:
        """Set the stream position, and return the new stream position.

          cookie
            Zero or an opaque number returned by tell().
          whence
            The relative position to seek from.

        Four operations are supported, given by the following argument
        combinations:

        - seek(0, SEEK_SET): Rewind to the start of the stream.
        - seek(cookie, SEEK_SET): Restore a previous position;
          'cookie' must be a number returned by tell().
        - seek(0, SEEK_END): Fast-forward to the end of the stream.
        - seek(0, SEEK_CUR): Leave the current stream position unchanged.

        Any other argument combinations are invalid,
        and may raise exceptions.
        """
        self._check_closed()
        if not self.buffer.seekable():
            raise UnsupportedOperation("underlying stream is not seekable")
        if whence == 1:
            if cookie != 0:
                raise UnsupportedOperation("can't do nonzero cur-relative seeks")
            cookie = self.tell()
        elif whence == 2:
            if cookie != 0:
                raise UnsupportedOperation("can't do nonzero end-relative seeks")
            self.flush()
            end = self._go(0, 2)
            self._mark_due = self._kind == 1 and end == 0
            return end
        elif whence != 0:
            raise ValueError(f"invalid whence ({whence}, should be 0, 1 or 2)")
        if cookie < 0:
            raise ValueError(f"negative seek position {cookie}")
        self.flush()
        self._go(cookie, 0)
        self._starting = self._kind == 1 and cookie == 0
        self._mark_due = self._starting
        return cookie

    def _go(self, offset: int, whence: int) -> int:
        self._enter()
        try:
            self._forget()
            return self.buffer.seek(offset, whence)
        finally:
            _leave(self)

    def truncate(self, pos: int | None = None, /) -> int:
        self.flush()
        return self.buffer.truncate(pos)


class StringIO(TextIOBase):
    """Text I/O implementation using an in-memory buffer.

    The initial_value argument sets the value of object.  The newline
    argument is like the one of TextIOWrapper's constructor.
    """

    # What was written at the end waits in _parts, joined to _text when it is read

    def __init__(self, initial_value: str | None = "", newline: str | None = "\n") -> None:
        super().__init__()
        _check_newline(newline)
        self._universal = newline is None or newline == ""
        self._translate = newline is None
        self._end = "\n" if newline is None or newline == "" else newline
        self._text = ""
        self._parts: list[str] = []
        self._size = 0
        self._at = 0
        self._seen = 0
        self._kept = 0
        self._redirects = 0
        if initial_value is not None and initial_value != "":
            self.write(initial_value)
            self._at = 0

    def __enter__(self) -> "StringIO":
        self._check_closed()
        return self

    def _check_closed(self) -> None:
        if self._closed:
            raise ValueError("I/O operation on closed file")
        if self._kept != 0:
            self._take_kept()

    def _snk_redirect(self, which: int, on: bool, /) -> None:
        """contextlib.redirect_stdout (which = 1) or redirect_stderr (2) to this object begins, or ends."""
        if on:
            self._check_closed()
            if self._kept == 0:
                self._kept = _open_kept_output()
            self._redirects += 1
            _push_output(which, self._kept)
            return
        _pop_output(which, self._kept)
        self._redirects -= 1
        number = self._kept
        if self._redirects == 0:
            self._kept = 0
        text = _take_kept_output(number)
        if self._redirects == 0:
            _close_kept_output(number)
        if text:
            self.write(text)

    def _take_kept(self) -> None:
        number = self._kept
        self._kept = 0
        text = _take_kept_output(number)
        if text:
            self.write(text)
        self._kept = number

    def _join(self) -> None:
        if self._parts:
            self._text += "".join(self._parts)
            self._parts = []

    @property
    def line_buffering(self) -> bool:
        self._check_closed()
        return False

    @property
    def newlines(self) -> str | None:
        self._check_closed()
        return _shown_line_ends(self._seen) if self._universal else None

    def readable(self) -> bool:
        """Returns True if the IO object can be read."""
        self._check_closed()
        return True

    def writable(self) -> bool:
        """Returns True if the IO object can be written."""
        self._check_closed()
        return True

    def seekable(self) -> bool:
        """Returns True if the IO object can be seeked."""
        self._check_closed()
        return True

    def close(self) -> None:
        """Close the IO object.

        Attempting any further operation after the object is closed
        will raise a ValueError.

        This method has no effect if the file is already closed.
        """
        self._closed = True
        self._text = ""
        self._parts = []

    def getvalue(self) -> str:
        """Retrieve the entire contents of the object."""
        self._check_closed()
        self._join()
        return self._text

    def read(self, size: int | None = -1, /) -> str:
        self._check_closed()
        self._join()
        out = self._text[self._at :] if size is None or size < 0 else self._text[self._at : self._at + size]
        self._at += len(out)
        return out

    def readline(self, size: int = -1, /) -> str:
        self._check_closed()
        self._join()
        if self._universal and not self._translate:
            end = self._text.find("\n", self._at) + 1
            cr = self._text.find("\r", self._at) + 1
            if cr > 0 and (end == 0 or cr < end):
                end = cr + 1 if end == cr + 1 else cr
        else:
            i = self._text.find(self._end, self._at)
            end = 0 if i < 0 else i + len(self._end)
        if end == 0:
            end = max(self._size, self._at)
        if size >= 0:
            end = min(end, self._at + size)
        line = self._text[self._at : end]
        self._at += len(line)
        return line

    def write(self, s: str, /) -> int:
        self._check_closed()
        text = s
        if self._universal and self._seen != 7:
            self._seen |= _line_ends(s)
        if self._translate and "\r" in s:
            text = s.replace("\r\n", "\n").replace("\r", "\n")
        elif len(self._end) == 2 or self._end == "\r":
            text = s.replace("\n", self._end)
        n = len(text)
        if self._at != self._size:
            self._join()
            if self._at > self._size:
                text = "\0" * (self._at - self._size) + text
                self._at = self._size
            else:
                self._text = self._text[: self._at] + text + self._text[self._at + n :]
                self._at += n
                self._size = max(self._size, self._at)
                return len(s)
        self._parts.append(text)
        self._size += len(text)
        self._at = self._size
        return len(s)

    def tell(self) -> int:
        """Tell the current file position."""
        self._check_closed()
        return self._at

    def seek(self, pos: int, whence: int = 0, /) -> int:
        """Change stream position.

        Seek to character offset pos relative to position indicated by whence:
            0  Start of stream (the default).  pos should be >= 0;
            1  Current position - pos must be 0;
            2  End of stream - pos must be 0.
        Returns the new absolute position.
        """
        self._check_closed()
        if whence == 0:
            if pos < 0:
                raise ValueError(f"Negative seek position {pos}")
            self._at = pos
        elif whence < 0 or whence > 2:
            raise ValueError(f"Invalid whence ({whence}, should be 0, 1 or 2)")
        elif pos != 0:
            raise OSError("Can't do nonzero cur-relative seeks")
        elif whence == 2:
            self._at = self._size
        return self._at

    def truncate(self, pos: int | None = None, /) -> int:
        """Truncate size to pos.

        The pos argument defaults to the current file position, as
        returned by tell().  The current file position is unchanged.
        Returns the new absolute position.
        """
        self._check_closed()
        n = self._at if pos is None else pos
        if n < 0:
            raise ValueError(f"Negative size value {n}")
        self._join()
        if n < self._size:
            self._text = self._text[:n]
            self._size = n
        return n


# -- the standard files -----------------------------------------------------------------------


@cpp("snakehead::write_output", raises=False, allocates=None, waits=True)
def _write_output(which: int, data: bytes, /) -> int:
    """Bytes to the output print() writes to (1) or the errors' (2), after what was printed."""
    ...


@cpp("snakehead::flush_output", raises=False, allocates=None, waits=True)
def _flush_output(which: int, /) -> int: ...


@cpp("snakehead::output_lines", raises=False, allocates=None, waits=True)
def _output_lines(which: int, on: bool, /) -> None:
    """Whether what is printed goes out at the end of each line."""
    ...


class _Standard(BufferedIOBase):
    """What sys.stdout and sys.stderr write to: the runtime's output, as print() does."""

    def __init__(self, which: int) -> None:
        super().__init__()
        self._which = which

    @property
    def name(self) -> str:
        return "<stdout>" if self._which == 1 else "<stderr>"

    def fileno(self) -> int:
        return self._which

    def isatty(self) -> bool:
        return lib.sys_isatty(self._which) != 0

    def writable(self) -> bool:
        return True

    def write(self, data: bytes, /) -> int:
        self._check_closed()
        r = _write_output(self._which, data)
        if r < 0:
            raise os_error(r)
        return len(data)

    def flush(self) -> None:
        self._check_closed()
        r = _flush_output(self._which)
        if r < 0:
            raise os_error(r)


_stdin: TextIOWrapper | None = None
_stdout: TextIOWrapper | None = None
_stderr: TextIOWrapper | None = None


def _ignored(file: str, e: OSError) -> None:
    """The end of a file without a name after its one write: an error of what still waited is told, as CPython's
    finalizer tells it, not raised."""
    _sys_stderr().write(f"Exception ignored while finalizing file {file}:\n{type(e).__name__}: {e}\n")


def _sys_stdin() -> TextIOWrapper:
    """sys.stdin"""
    global _stdin
    made = _stdin
    if made is not None:
        return made
    raw = FileIO(0, "r", closefd=False)
    raw._name = "<stdin>"
    # (universal newlines on Windows alone, as CPython makes it)
    f = TextIOWrapper(BufferedReader(raw), newline=None if lib.sys_is_windows() else "\n")
    f.mode = "r"
    _stdin = f
    return f


def _sys_stdout() -> TextIOWrapper:
    """sys.stdout"""
    global _stdout
    made = _stdout
    if made is not None:
        return made
    f = TextIOWrapper(_Standard(1))
    f.mode = "w"
    f.line_buffering = f.isatty()
    _stdout = f
    return f


def _sys_stderr() -> TextIOWrapper:
    """sys.stderr"""
    global _stderr
    made = _stderr
    if made is not None:
        return made
    f = TextIOWrapper(_Standard(2), errors="backslashreplace", line_buffering=True)
    f.mode = "w"
    _stderr = f
    return f


# `sys.stdout = f` and `sys.stderr = f` (Syntax.Implicit_import): what is printed goes to f, and the module's own reads of the
# name give f. Another module has the stream, whose text goes there too.
_stdout_now: TextIOBase | None = None
_stderr_now: TextIOBase | None = None


def _now_sys_stdout() -> TextIOBase:
    """sys.stdout, in a module that assigns it"""
    now = _stdout_now
    return _sys_stdout() if now is None else now


def _now_sys_stderr() -> TextIOBase:
    """sys.stderr, in a module that assigns it"""
    now = _stderr_now
    return _sys_stderr() if now is None else now


def _assigned(which: int, old: TextIOBase | None, f: TextIOBase) -> TextIOBase | None:
    standard = isinstance(f, TextIOWrapper) and isinstance(f.buffer, _Standard)
    if not standard and not isinstance(f, StringIO):
        raise TypeError("sys.stdout and sys.stderr take an io.StringIO or one another here (contextlib.redirect_stdout() takes a file)")
    if isinstance(old, StringIO):
        old._snk_redirect(which, False)
    elif isinstance(old, TextIOWrapper):
        old._snk_redirect(which, False)
    if isinstance(f, StringIO):
        f._snk_redirect(which, True)
        return f
    own: TextIOWrapper = _sys_stdout() if which == 1 else _sys_stderr()
    if f is own or not isinstance(f, TextIOWrapper):
        return None
    f._snk_redirect(which, True)
    return f


def _set_sys_stdout(f: TextIOBase) -> None:
    global _stdout_now
    _stdout_now = _assigned(1, _stdout_now, f)


def _set_sys_stderr(f: TextIOBase) -> None:
    global _stderr_now
    _stderr_now = _assigned(2, _stderr_now, f)


def _own_sys_stdout() -> TextIOWrapper:
    """sys.__stdout__"""
    return _sys_stdout()


def _own_sys_stderr() -> TextIOWrapper:
    """sys.__stderr__"""
    return _sys_stderr()


def input(prompt: str = "", /) -> str:
    """Read a string from standard input.  The trailing newline is stripped.

    The prompt string, if given, is printed to standard output without a
    trailing newline before reading input.

    If the user hits EOF (*nix: Ctrl-D, Windows: Ctrl-Z+Return), raise EOFError.

    (The compiler passes the text of a prompt that is not a str.)
    """
    out = _sys_stdout()
    out.write(prompt)
    out.flush()
    line = _sys_stdin().readline()
    if not line:
        raise EOFError("EOF when reading a line")
    return line[:-1] if line.endswith("\n") else line


# -- open() ----------------------------------------------------------------------------------


def _buffered(raw: FileIO, mode: str, buffering: int) -> BufferedIOBase:
    size = buffering if buffering > 1 else DEFAULT_BUFFER_SIZE
    if "+" in mode:
        try:
            return BufferedRandom(raw, size)
        except OSError:
            raw.close()   # (a pipe: not seekable)
            raise
    if "r" in mode:
        return BufferedReader(raw, size)
    return BufferedWriter(raw, size)


# The modes of bytes, as typeshed names them (OpenBinaryMode)
_Reading: TypeAlias = Literal["rb", "br"]
_Writing: TypeAlias = Literal["wb", "bw", "ab", "ba", "xb", "bx"]
_Updating: TypeAlias = Literal["rb+", "r+b", "+rb", "br+", "b+r", "+br", "wb+", "w+b", "+wb", "bw+", "b+w", "+bw",
                               "ab+", "a+b", "+ab", "ba+", "b+a", "+ba", "xb+", "x+b", "+xb", "bx+", "b+x", "+bx"]


_Text: TypeAlias = Literal["r", "rt", "tr", "r+", "+r", "rt+", "r+t", "+rt", "tr+", "t+r", "+tr",
                           "w", "wt", "tw", "w+", "+w", "wt+", "w+t", "+wt", "tw+", "t+w", "+tw",
                           "a", "at", "ta", "a+", "+a", "at+", "a+t", "+at", "ta+", "t+a", "+ta",
                           "x", "xt", "tx", "x+", "+x", "xt+", "x+t", "+xt", "tx+", "t+x", "+tx"]


def open_as(file: str | PathLike | int, mode: str, buffering: int, encoding: str | None, errors: str | None,
            newline: str | None, closefd: bool) -> TextIOWrapper | FileIO | BufferedReader | BufferedWriter | BufferedRandom:
    """open() with a mode that is not known here (pathlib's)."""
    for i, c in enumerate(mode):
        if c not in "rwxabt+" or c in mode[:i]:
            raise ValueError(f"invalid mode: {mode!r}")
    binary = "b" in mode
    if binary and "t" in mode:
        raise ValueError("can't have text and binary mode at once")
    if len([c for c in mode if c in "rwxa"]) > 1:
        raise ValueError("must have exactly one of create/read/write/append mode")
    if binary and encoding is not None:
        raise ValueError("binary mode doesn't take an encoding argument")
    if binary and errors is not None:
        raise ValueError("binary mode doesn't take an errors argument")
    if binary and newline is not None:
        raise ValueError("binary mode doesn't take a newline argument")
    if buffering == 0 and not binary:
        raise ValueError("can't have unbuffered text I/O")
    raw = FileIO(file, mode.replace("t", ""), closefd)
    if buffering == 0:
        return raw
    if not binary:
        line_buffering = buffering == 1 or (buffering < 0 and raw._waits != 0 and raw.isatty())
        try:
            f = TextIOWrapper(_buffered(raw, mode, buffering), encoding, errors, newline, line_buffering)
        except (LookupError, ValueError):
            raw.close()
            raise
        f.mode = mode
        return f
    size = buffering if buffering > 1 else DEFAULT_BUFFER_SIZE
    if "+" in mode:
        return BufferedRandom(raw, size)
    if "r" in mode:
        return BufferedReader(raw, size)
    return BufferedWriter(raw, size)


def open_dynamic(file: str, mode: str = "r", buffering: int = -1, encoding: str | None = None, errors: str | None = None,
                 newline: str | None = None) -> TextIOWrapper | FileIO | BufferedReader | BufferedWriter | BufferedRandom:
    """open() of dynamic code, whose path and mode are Anys (Check.overload_call)."""
    return open_as(file, mode, buffering, encoding, errors, newline, True)


@overload
def open(file: str | PathLike | int, mode: _Text = "r", buffering: int = -1, encoding: str | None = None,
         errors: str | None = None, newline: str | None = None, closefd: bool = True) -> TextIOWrapper: ...
@overload
def open(file: str | PathLike | int, mode: _Reading, buffering: Literal[0], encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> FileIO: ...
@overload
def open(file: str | PathLike | int, mode: _Writing, buffering: Literal[0], encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> FileIO: ...
@overload
def open(file: str | PathLike | int, mode: _Updating, buffering: Literal[0], encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> FileIO: ...
@overload
def open(file: str | PathLike | int, mode: _Reading, buffering: int = -1, encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> BufferedReader: ...
@overload
def open(file: str | PathLike | int, mode: _Writing, buffering: int = -1, encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> BufferedWriter: ...
@overload
def open(file: str | PathLike | int, mode: _Updating, buffering: int = -1, encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> BufferedRandom: ...
def open(file: str | PathLike | int, mode: str = "r", buffering: int = -1, encoding: str | None = None, errors: str | None = None,
         newline: str | None = None, closefd: bool = True) -> TextIOWrapper | FileIO | BufferedReader | BufferedWriter | BufferedRandom:
    """Open file and return a stream.  Raise OSError upon failure.

    file is either a text giving the name (and the path if the file isn't in
    the current working directory) of the file to be opened or an integer
    file descriptor of the file to be wrapped. (If a file descriptor is given,
    it is closed when the returned I/O object is closed, unless closefd is set
    to False.)

    mode is an optional string that specifies the mode in which the file is
    opened. It defaults to 'r' which means open for reading in text mode.
    Other common values are 'w' for writing (truncating the file if it already
    exists), 'x' for exclusive creation of a new file, and 'a' for appending.

    buffering is an optional integer used to set the buffering policy.
    Pass 0 to switch buffering off (only allowed in binary mode), 1 to select
    line buffering (only usable in text mode), and an integer > 1 to indicate
    the size of a fixed-size chunk buffer.

    Snakehead: the mode is a literal, which chooses the class of the result, and
    buffering=0 is written as a literal.
    """
    if closefd and isinstance(file, str):
        return open_dynamic(file, mode, buffering, encoding, errors, newline)
    return open_as(file, mode, buffering, encoding, errors, newline, closefd)
