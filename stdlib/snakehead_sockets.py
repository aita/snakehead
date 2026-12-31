# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""What socket and ssl have in typed code: the Enums (so that typed and dynamic code both have their members), the part of a socket
that carries bytes, and SocketIO, on which io's buffers stand. The numbers of the families are Linux's on every system
(runtime/native/socket.cpp has the system's own). Not a module of CPython's.

SocketIO and the docstrings are those of CPython 3.14's Lib/socket.py and Modules/socketmodule.c. Copyright (c) 2001 Python Software
Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's
LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; SocketIO below FileIO, whose reads and writes are the socket's.
"""

import io
from enum import IntEnum
from time import monotonic
from typing import Any, Final

from snakehead.pragma import cpp
from snakehead_files import EINTR, check_signals, os_error

__all__ = ["AF_INET", "AF_INET6", "AF_UNIX", "AF_UNSPEC", "SOCK_CLOEXEC", "SOCK_DGRAM", "SOCK_NONBLOCK", "SOCK_RAW", "SOCK_RDM",
           "SOCK_SEQPACKET", "SOCK_STREAM", "TIMED_OUT", "AddressFamily", "Endpoint", "SocketIO", "SocketKind", "again", "deadline",
           "family_of", "kind_of"]


class AddressFamily(IntEnum):
    AF_UNSPEC = 0
    AF_UNIX = 1
    AF_INET = 2
    AF_INET6 = 10


class SocketKind(IntEnum):
    SOCK_STREAM = 1
    SOCK_DGRAM = 2
    SOCK_RAW = 3
    SOCK_RDM = 4
    SOCK_SEQPACKET = 5
    SOCK_NONBLOCK = 2048
    SOCK_CLOEXEC = 524288


AF_UNSPEC: Final = AddressFamily.AF_UNSPEC
AF_UNIX: Final = AddressFamily.AF_UNIX
AF_INET: Final = AddressFamily.AF_INET
AF_INET6: Final = AddressFamily.AF_INET6
SOCK_STREAM: Final = SocketKind.SOCK_STREAM
SOCK_DGRAM: Final = SocketKind.SOCK_DGRAM
SOCK_RAW: Final = SocketKind.SOCK_RAW
SOCK_RDM: Final = SocketKind.SOCK_RDM
SOCK_SEQPACKET: Final = SocketKind.SOCK_SEQPACKET
SOCK_NONBLOCK: Final = SocketKind.SOCK_NONBLOCK
SOCK_CLOEXEC: Final = SocketKind.SOCK_CLOEXEC


def kind_of(number: int) -> SocketKind:
    return SocketKind(number)


def family_of(number: int) -> AddressFamily:
    return AddressFamily(number)


# -- a socket's bytes ------------------------------------------------------------------------

# (runtime/include/snakehead/native.hpp)


@cpp("snakehead::socket::data", allocates=None)
def _data(reply: Any) -> bytes: ...


@cpp("snakehead::socket::left", allocates=None)
def _left(reply: Any) -> int: ...


@cpp("snakehead::socket::recv", raises=False, waits=True, allocates="allocates a reply")
def _recv(fd: int, size: int, flags: int, timeout: float) -> Any: ...


@cpp("snakehead::socket::send", raises=False, waits=True, allocates=None)
def _send(fd: int, data: bytes, at: int, flags: int, address: bytes, timeout: float) -> int: ...


@cpp("snakehead::socket::wait", raises=False, waits=True, allocates=None)
def _wait(fd: int, writing: bool, timeout: float) -> int: ...


# The result of a call whose timeout is over: no errno
TIMED_OUT: Final = -1000000000


def deadline(seconds: float) -> float:
    """When an operation with this timeout ends; only one that waits has an end."""
    return monotonic() + seconds if seconds > 0.0 else 0.0


def again(r: int, seconds: float, until: float) -> float:
    """After a call that failed: the time left where a signal interrupted it, or the error."""
    if r == TIMED_OUT:
        raise TimeoutError("timed out")
    if r != EINTR:
        raise os_error(r)
    check_signals()
    if seconds <= 0.0:
        return seconds
    return max(until - monotonic(), 0.000001)


class Endpoint:
    """The part of a socket that carries bytes: its descriptor, its timeout (-1.0: none), recv() and what is sent."""

    def __init__(self) -> None:
        self._snk_fd = -1
        self._snk_seconds = -1.0

    def fileno(self) -> int:
        """fileno() -> integer

        Return the integer file descriptor of the socket."""
        return self._snk_fd

    def recv(self, bufsize: int, flags: int = 0, /) -> bytes:
        """recv(buffersize[, flags]) -> data

        Receive up to buffersize bytes from the socket.  For the optional flags
        argument, see the Unix manual.  When no data is available, block until
        at least one byte is available or until the remote end is closed.  When
        the remote end is closed and all data is read, return the empty string."""
        if bufsize < 0:
            raise ValueError("negative buffersize in recv")
        seconds = self._snk_seconds
        until = deadline(seconds)
        while True:
            reply = _recv(self._snk_fd, bufsize, flags, seconds)
            r = _left(reply)
            if r >= 0:
                return _data(reply)
            seconds = again(r, seconds, until)

    def _snk_sent(self, data: bytes, at: int, flags: int, address: bytes, seconds: float) -> int:
        until = deadline(seconds)
        while True:
            r = _send(self._snk_fd, data, at, flags, address, seconds)
            if r >= 0:
                return r
            seconds = again(r, seconds, until)

    def _snk_send(self, data: bytes, flags: int) -> int:
        return self._snk_sent(data, 0, flags, b"", self._snk_seconds)

    def _snk_sendall(self, data: bytes, flags: int) -> None:
        n = len(data)
        seconds = self._snk_seconds
        until = deadline(seconds)
        at = 0
        while True:
            at += self._snk_sent(data, at, flags, b"", seconds)
            if at >= n:
                return
            check_signals()
            if seconds > 0.0:
                seconds = until - monotonic()
                if seconds <= 0.0:
                    raise TimeoutError("timed out")

    def _snk_ready(self, seconds: float) -> bool:
        """Whether there is something to read, or a connection to accept, within the time (-1.0: as long as it takes)."""
        until = deadline(seconds)
        while True:
            r = _wait(self._snk_fd, False, seconds)
            if r >= 0:
                return r > 0
            seconds = again(r, seconds, until)

    def _decref_socketios(self) -> None:
        """A file of makefile() was closed."""


class SocketIO(io.FileIO):
    """Raw I/O implementation for stream sockets.

    This class supports the makefile() method on sockets.  It provides
    the raw I/O interface on top of a socket object.
    """

    # io's buffered classes read by _take() and _take_into(), and hand over what they are to write by _put(); it
    # waits here, up to _size bytes, until a flush.

    def __init__(self, sock: Endpoint, mode: str) -> None:
        if mode not in ("r", "w", "rw", "rb", "wb", "rwb"):
            raise ValueError("invalid mode: %r" % mode)
        super().__init__(-0x534E4B, "r+" if "r" in mode and "w" in mode else "a" if "w" in mode else "r", False)
        self._sock = sock
        self._mode = mode if "b" in mode else mode + "b"
        self._timeout_occurred = False
        self._parts: list[bytes] = []
        self._waiting = 0
        self._size = 0

    @property
    def mode(self) -> str:
        return self._mode

    def shown_name(self) -> str:
        return repr(-1 if self.closed else self._sock.fileno())

    def __repr__(self) -> str:
        return "<socket.SocketIO [closed]>" if self.closed else f"<socket.SocketIO name={self.shown_name()} mode={self._mode!r}>"

    def fileno(self) -> int:
        """Return the file descriptor of the underlying socket."""
        self._check_closed()
        return self._sock.fileno()

    def isatty(self) -> bool:
        return False

    def seekable(self) -> bool:
        if self.closed:
            raise ValueError("I/O operation on closed socket.")
        return False

    def readable(self) -> bool:
        """True if the SocketIO is open for reading."""
        if self.closed:
            raise ValueError("I/O operation on closed socket.")
        return "r" in self._mode

    def writable(self) -> bool:
        """True if the SocketIO is open for writing."""
        if self.closed:
            raise ValueError("I/O operation on closed socket.")
        return "w" in self._mode

    def seek(self, offset: int, whence: int = 0, /) -> int:
        raise io.UnsupportedOperation("seek")

    def tell(self) -> int:
        raise io.UnsupportedOperation("tell")

    def truncate(self, size: int | None = None, /) -> int:
        raise io.UnsupportedOperation("truncate")

    def _take(self, n: int) -> bytes:
        if self._timeout_occurred:
            raise OSError("cannot read from timed out object")
        try:
            return self._sock.recv(n)
        except TimeoutError:
            self._timeout_occurred = True
            raise

    def _take_into(self, buffer: bytearray) -> int:
        data = self._take(len(buffer))
        buffer[: len(data)] = data
        return len(data)

    def readall(self) -> bytes:
        """Read until EOF, using multiple read() call."""
        self._check_closed()
        parts: list[bytes] = []
        while True:
            data = self._take(65536)
            if not data:
                return b"".join(parts)
            parts.append(data)

    def write(self, data: bytes, /) -> int:
        """Write the given bytes or bytearray object *b* to the socket
        and return the number of bytes written.  This can be less than
        len(b) if not all data could be written.
        """
        self._check_closed()
        if "w" not in self._mode:
            raise io.UnsupportedOperation("File or stream is not writable.")
        return self._sock._snk_send(data, 0)

    def _start_buffer(self, size: int) -> None:
        self._size = size

    def _pending(self) -> int:
        return self._waiting

    def _put(self, data: bytes) -> None:
        if self._waiting + len(data) > self._size:
            self._flush_pending()
            if len(data) >= self._size:
                self._sock._snk_sendall(data, 0)
                return
        self._parts.append(data)
        self._waiting += len(data)

    def _flush_pending(self) -> None:
        if self._waiting:
            data = b"".join(self._parts)
            self._parts = []
            self._waiting = 0
            self._sock._snk_sendall(data, 0)

    def _end(self, drain: bool) -> None:
        if not self._closed:
            sock = self._sock
            try:
                if drain:
                    self._flush_pending()
            finally:
                self._closed = True
                sock._decref_socketios()
