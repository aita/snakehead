# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body, overload-overlap"
"""io: open() and the classes of files, over the system's functions in snakehead_system.

Binary files: FileIO (the descriptor alone), BufferedReader, BufferedWriter and BufferedRandom over
one, and BytesIO in memory, under IOBase, RawIOBase and BufferedIOBase. The design is
docs/design/files.md: a call that a signal interrupted passes a safe point, which raises
KeyboardInterrupt after a Ctrl+C, and is made again (PEP 475); the bytes a writer holds are in C
memory (sys_file), so that a file the program let go of is flushed and closed when the collector
finds it, and those still open at the program's end then.

Narrower than typeshed: a path is a str; write() takes a bytes; readinto() a bytearray; no
opener=, detach() or memoryview; the buffered classes take a FileIO; no weak references, and no
attributes set on a file but its own. UnsupportedOperation derives from OSError alone (a class has
one base), where CPython's is a ValueError too.

The behaviour, the messages and the public docstrings are CPython 3.14's Lib/_pyio.py and
Modules/_io. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the buffers, and the calls of the system through snakehead.ffi.
"""

from collections.abc import Iterator
from types import TracebackType
from typing import Final, Literal, TypeAlias, overload

from snakehead_system import ffi, lib
from snakehead import cpp

__all__ = ["DEFAULT_BUFFER_SIZE", "SEEK_CUR", "SEEK_END", "SEEK_SET", "BufferedIOBase", "BufferedRandom",
           "BufferedReader", "BufferedWriter", "BytesIO", "FileIO", "IOBase", "RawIOBase", "UnsupportedOperation", "open"]

DEFAULT_BUFFER_SIZE: Final = 131072

SEEK_SET: Final = 0
SEEK_CUR: Final = 1
SEEK_END: Final = 2

# -EINTR (the same on every system), and the flags of sys_open (snakehead_system_build.py)
_EINTR: Final = -4
_READ: Final = 1
_WRITE: Final = 2
_CREATE: Final = 4
_EXCL: Final = 8
_TRUNC: Final = 16
_APPEND: Final = 32


class UnsupportedOperation(OSError):
    pass


# -- the system ----------------------------------------------------------------------------


@cpp("snakehead::check_signals")
def _check_signals() -> None:
    """After a call that a signal interrupted: KeyboardInterrupt if it was a Ctrl+C."""
    ...


@cpp("snakehead::request_collection", raises=False)
def _request_collection() -> None:
    """A whole collection at the program's next safe point."""
    ...


def _error(code: int) -> OSError:
    """The OSError of an error a function of snakehead_system gave."""
    n = lib.sys_strerror(code)
    text = ffi.buffer(lib.sys_data(), n)[:].decode("utf-8", "replace")
    if code <= -65536:
        return OSError(0, text, None, -code - 65536)
    return OSError(-code, text)


def _path_error(code: int, path: str) -> OSError:
    n = lib.sys_strerror(code)
    text = ffi.buffer(lib.sys_data(), n)[:].decode("utf-8", "replace")
    if code <= -65536:
        return OSError(0, text, path, -code - 65536)
    return OSError(-code, text, path)


def _encode_path(path: str) -> bytes:
    """A path as snakehead_system takes it: the bytes of its name, on Windows the UTF-8 of its UTF-16."""
    if "\0" in path:
        raise ValueError("embedded null byte")
    if lib.sys_is_windows():
        return path.encode("utf-8", "surrogatepass")
    return path.encode("utf-8", "surrogateescape")


# -- the base classes ----------------------------------------------------------------------


class IOBase:
    """The abstract base class for all I/O classes.

    This class provides dummy implementations for many methods that
    derived classes can override selectively; the default implementations
    represent a file that cannot be read, written or seeked.
    """

    def __init__(self) -> None:
        self._closed = False

    @property
    def closed(self) -> bool:
        return self._closed

    def _check_closed(self) -> None:
        if self.closed:
            raise ValueError("I/O operation on closed file.")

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
            if most > 0 and n >= most:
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

    def readinto(self, buffer: bytearray, /) -> int:
        data = self.read(len(buffer))
        buffer[: len(data)] = data
        return len(data)

    def readinto1(self, buffer: bytearray, /) -> int:
        data = self.read1(len(buffer))
        buffer[: len(data)] = data
        return len(data)


# -- the raw file --------------------------------------------------------------------------


def _open_path(path: str, flags: int, closefd: bool) -> int:
    if not closefd:
        raise ValueError("Cannot use closefd=False with file name")
    name = _encode_path(path)
    fd = lib.sys_open(name, flags)
    while fd == _EINTR:
        _check_signals()
        fd = lib.sys_open(name, flags)
    if fd < 0:
        raise _path_error(fd, path)
    r = lib.sys_check(fd)
    if r < 0:
        lib.sys_close(fd)
        raise _path_error(r, path)
    return fd


def _checked_descriptor(fd: int) -> int:
    if fd < 0:
        raise ValueError("negative file descriptor")
    r = lib.sys_check(fd)
    if r < 0:
        raise _error(r)
    return fd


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

    def __init__(self, file: str | int, mode: str = "r", closefd: bool = True) -> None:
        super().__init__()
        self._closed = True
        self.name = file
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
        fd = _open_path(file, flags, closefd) if isinstance(file, str) else _checked_descriptor(file)
        # a pipe or a terminal: a read of it waits, and a Ctrl+C ends the wait
        self._waits = lib.sys_check(fd)
        self._file = ffi.gc(lib.file_new(fd, 1 if closefd else 0), lib.file_free)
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
        name = self.name
        shown = repr(name) if isinstance(name, str) else repr(name)
        return f"<_io.FileIO name={shown} mode={self.mode!r} closefd={self.closefd}>"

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
            self._seekable = 1 if lib.sys_seek(self._fd, 0, 1) >= 0 else 0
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
        r = lib.sys_seek(self._fd, offset, whence)
        if r < 0:
            raise _error(r)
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
        while r == _EINTR:
            _check_signals()
            r = lib.sys_truncate(self._fd, n)
        if r < 0:
            raise _error(r)
        return n

    def _take(self, n: int) -> bytes:
        """One read of the system's, of up to n bytes."""
        r = lib.sys_read(self._fd, n, self._waits)
        while r == _EINTR:
            _check_signals()
            r = lib.sys_read(self._fd, n, self._waits)
        if r < 0:
            raise _error(r)
        return ffi.buffer(lib.sys_data(), r)[:]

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
        first = self._take(lib.sys_size_left(self._fd) + 1)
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

    def readinto(self, buffer: bytearray, /) -> int:
        data = self.read(len(buffer))
        buffer[: len(data)] = data
        return len(data)

    def write(self, data: bytes, /) -> int:
        """Write buffer b to file, return number of bytes written.

        Only makes one system call, so not all of the data may be written.
        The number of bytes actually written is returned.
        """
        self._check_closed()
        if not self._flags & _WRITE:
            raise UnsupportedOperation("File not open for writing")
        r = lib.file_write(self._file, data, 0, len(data))
        while r == _EINTR:
            _check_signals()
            r = lib.file_write(self._file, data, 0, len(data))
        if r < 0:
            raise _error(r)
        return r

    def close(self) -> None:
        """Close the file.

        A closed file cannot be used for further I/O operations.  close() may be
        called more than once without error.
        """
        if not self._closed:
            self._closed = True
            r = lib.file_close(self._file)
            if r < 0:
                raise _error(r)

    # the bytes that wait to be written, which the buffered classes put in the record

    def _start_buffer(self, size: int) -> None:
        r = lib.file_buffer(self._file, size)
        if r < 0:
            raise MemoryError()

    def _pending(self) -> int:
        return lib.file_pending(self._file)

    def _put(self, data: bytes) -> None:
        n = len(data)
        at = 0
        while at < n:
            r = lib.file_put(self._file, data, at, n - at)
            if r >= 0:
                at += r
            elif r == _EINTR:
                _check_signals()
            else:
                raise _error(r)

    def _flush_pending(self) -> None:
        r = lib.file_flush(self._file)
        while r == _EINTR:
            _check_signals()
            r = lib.file_flush(self._file)
        if r < 0:
            raise _error(r)


# -- the buffered files ---------------------------------------------------------------------


class _Buffered(BufferedIOBase):
    """BufferedReader, BufferedWriter and BufferedRandom: _data[_pos:] is what was read ahead of the
    file's position; the bytes written wait in the raw file's record. Never both at once."""

    def __init__(self, raw: FileIO, buffer_size: int) -> None:
        super().__init__()
        if buffer_size <= 0:
            raise ValueError("buffer size must be strictly positive")
        self.raw = raw
        self._size = buffer_size
        self._data = b""
        self._pos = 0

    @property
    def closed(self) -> bool:
        return self.raw._closed

    @property
    def name(self) -> str | int:
        return self.raw.name

    @property
    def mode(self) -> str:
        return self.raw.mode

    def _shown(self, kind: str) -> str:
        name = self.raw.name
        shown = repr(name) if isinstance(name, str) else repr(name)
        return f"<_io.{kind} name={shown}>"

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
        """What waits to be written to the system; the position back to where the program is, if
        the system may be asked where that is."""
        if self.raw._pending() > 0:
            self.raw._flush_pending()

    def close(self) -> None:
        if not self.raw._closed:
            self._data = b""
            self._pos = 0
            try:
                self.flush()
            finally:
                self.raw.close()

    def __iter__(self) -> Iterator[bytes]:
        self._check_closed()
        while True:
            # (_readline() in place, for a line that was read ahead)
            end = self._data.find(b"\n", self._pos) + 1
            if end > 0:
                line = self._data[self._pos : end]
                self._pos = end
            else:
                line = self.readline()
                if not line:
                    return
            yield line

    # reading

    def _fill(self) -> bool:
        """More bytes ahead, after the ones there; False at the end of the file."""
        more = self.raw._take(self._size)
        if not more:
            return False
        self._data = self._data[self._pos :] + more if self._pos < len(self._data) else more
        self._pos = 0
        return True

    def _read(self, size: int | None) -> bytes:
        if self.raw._closed:
            raise ValueError("read of closed file")
        self._settle()
        n = -1 if size is None else size
        if n < -1:
            raise ValueError("read length must be non-negative or -1")
        have = len(self._data) - self._pos
        if n < 0:
            ahead = self._data[self._pos :]
            self._data = b""
            self._pos = 0
            rest = self.raw.readall()
            return ahead + rest if ahead else rest
        if n <= have:
            out = self._data[self._pos : self._pos + n]
            self._pos += n
            return out
        if n - have < self._size:
            while n > len(self._data) - self._pos and self._fill():
                pass
            out = self._data[self._pos : self._pos + n]
            self._pos += len(out)
            return out
        parts = [self._data[self._pos :]]
        self._data = b""
        self._pos = 0
        while have < n:
            more = self.raw._take(n - have)
            if not more:
                break
            parts.append(more)
            have += len(more)
        return b"".join(parts)

    def _read1(self, size: int | None) -> bytes:
        if self.raw._closed:
            raise ValueError("read of closed file")
        self._settle()
        n = self._size if size is None or size < 0 else size
        if n == 0:
            return b""
        if self._pos >= len(self._data):
            if n >= self._size:
                return self.raw._take(n)
            self._fill()
        out = self._data[self._pos : self._pos + n]
        self._pos += len(out)
        return out

    def _peek(self) -> bytes:
        if self.raw._closed:
            raise ValueError("peek of closed file")
        self._settle()
        if self._pos >= len(self._data):
            self._fill()
        return self._data[self._pos :]

    def _readline(self, size: int | None) -> bytes:
        if self.raw._closed:
            raise ValueError("readline of closed file")
        self._settle()
        limit = -1 if size is None else size
        start = 0
        while True:
            end = self._data.find(b"\n", self._pos + start) + 1
            if end == 0:
                start = len(self._data) - self._pos
                if limit < 0 or start < limit:
                    if self._fill():
                        continue
                end = len(self._data)
            if limit >= 0:
                end = min(end, self._pos + limit)
            line = self._data[self._pos : end]
            self._pos = end
            return line

    # writing

    def _write(self, data: bytes) -> int:
        if self.raw._closed:
            raise ValueError("write to closed file")
        if self._data:
            self._forget()
        self.raw._put(data)
        return len(data)

    def _forget(self) -> None:
        """Drop what was read ahead, the file's position back where the program is."""
        ahead = len(self._data) - self._pos
        self._data = b""
        self._pos = 0
        if ahead > 0:
            self.raw.seek(-ahead, 1)

    # both

    def seek(self, offset: int, whence: int = 0, /) -> int:
        if self.raw._closed:
            raise ValueError("seek of closed file")
        if whence < 0 or whence > 2:
            raise ValueError(f"whence value {whence} unsupported")
        if not self.raw.seekable():
            raise UnsupportedOperation("File or stream is not seekable.")
        self._settle()
        ahead = len(self._data) - self._pos
        if ahead > 0 and whence != 2:
            # inside what was read ahead: nothing to read again
            at = self.raw.seek(0, 1) - ahead
            move = offset - at if whence == 0 else offset
            if -self._pos <= move <= ahead:
                self._pos += move
                return at + move
        if whence == 1:
            offset -= ahead
        self._data = b""
        self._pos = 0
        return self.raw.seek(offset, whence)

    def tell(self) -> int:
        at = self.raw.seek(0, 1)
        return at - (len(self._data) - self._pos) + self.raw._pending()

    def _truncate(self, size: int | None) -> int:
        if self.raw._closed:
            raise ValueError("truncate of closed file")
        self._settle()
        self._forget()
        return self.raw.truncate(size)


class BufferedReader(_Buffered):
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
        return self._read(size)

    def read1(self, size: int | None = -1, /) -> bytes:
        """Read and return up to size bytes, with at most one read() call to the underlying raw stream."""
        return self._read1(size)

    def peek(self, size: int = 0, /) -> bytes:
        """Return bytes from the stream without advancing the position."""
        return self._peek()

    def readline(self, size: int | None = -1, /) -> bytes:
        return self._readline(size)

    def truncate(self, size: int | None = None, /) -> int:
        self._check_closed()
        raise UnsupportedOperation("truncate")


class BufferedWriter(_Buffered):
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

    def write(self, data: bytes, /) -> int:
        """Write buffer b to the IO stream.

        Return the number of bytes written, which is always
        the length of b in bytes.
        """
        return self._write(data)

    def truncate(self, size: int | None = None, /) -> int:
        return self._truncate(size)


class BufferedRandom(_Buffered):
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
        raw._start_buffer(buffer_size)

    def __enter__(self) -> "BufferedRandom":
        self._check_closed()
        return self

    def __repr__(self) -> str:
        return self._shown("BufferedRandom")

    def read(self, size: int | None = -1, /) -> bytes:
        """Read and return up to n bytes."""
        return self._read(size)

    def read1(self, size: int | None = -1, /) -> bytes:
        """Read and return up to size bytes, with at most one read() call to the underlying raw stream."""
        return self._read1(size)

    def peek(self, size: int = 0, /) -> bytes:
        """Return bytes from the stream without advancing the position."""
        return self._peek()

    def readline(self, size: int | None = -1, /) -> bytes:
        return self._readline(size)

    def write(self, data: bytes, /) -> int:
        """Write buffer b to the IO stream."""
        return self._write(data)

    def truncate(self, size: int | None = None, /) -> int:
        return self._truncate(size)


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


# -- open() ----------------------------------------------------------------------------------


# The modes of bytes, as typeshed names them (OpenBinaryMode)
_Reading: TypeAlias = Literal["rb", "br"]
_Writing: TypeAlias = Literal["wb", "bw", "ab", "ba", "xb", "bx"]
_Updating: TypeAlias = Literal["rb+", "r+b", "+rb", "br+", "b+r", "+br", "wb+", "w+b", "+wb", "bw+", "b+w", "+bw",
                               "ab+", "a+b", "+ab", "ba+", "b+a", "+ba", "xb+", "x+b", "+xb", "bx+", "b+x", "+bx"]


@overload
def open(file: str | int, mode: _Reading, buffering: Literal[0], encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> FileIO: ...
@overload
def open(file: str | int, mode: _Writing, buffering: Literal[0], encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> FileIO: ...
@overload
def open(file: str | int, mode: _Updating, buffering: Literal[0], encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> FileIO: ...
@overload
def open(file: str | int, mode: _Reading, buffering: int = -1, encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> BufferedReader: ...
@overload
def open(file: str | int, mode: _Writing, buffering: int = -1, encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> BufferedWriter: ...
@overload
def open(file: str | int, mode: _Updating, buffering: int = -1, encoding: None = None, errors: None = None,
         newline: None = None, closefd: bool = True) -> BufferedRandom: ...
def open(file: str | int, mode: str = "r", buffering: int = -1, encoding: str | None = None, errors: str | None = None,
         newline: str | None = None, closefd: bool = True) -> FileIO | BufferedReader | BufferedWriter | BufferedRandom:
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
    raw = FileIO(file, mode, closefd)
    if buffering == 0:
        return raw
    size = buffering if buffering > 1 else DEFAULT_BUFFER_SIZE
    if "+" in mode:
        return BufferedRandom(raw, size)
    if "r" in mode:
        return BufferedReader(raw, size)
    return BufferedWriter(raw, size)
