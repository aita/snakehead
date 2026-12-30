# SPDX-License-Identifier: MIT AND PSF-2.0
"""What the files of gzip, bz2, lzma and compression.zstd share: a compressed file read through a buffer, and the
file class each of theirs derives from.

CPython 3.14's Lib/compression/_common/_streams.py (DecompressReader), and what the four file classes there have in
common (Lib/gzip.py, Lib/bz2.py, Lib/lzma.py, Lib/compression/zstd/_zstdfile.py).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the reader has the buffer that an io.BufferedReader is there; a decompressor is a Decoder.
"""

import io
from collections.abc import Iterator
from io import _BinaryBase
from snakehead_files import PathLike

__all__ = ["CompressedFile", "DecompressReader", "Decoder", "as_text", "check_text", "end_of_file", "underlying"]


def end_of_file() -> EOFError:
    return EOFError("Compressed file ended before the end-of-stream marker was reached")


def underlying(file: str | PathLike | _BinaryBase, mode: str) -> _BinaryBase:
    """The file given, or the one of that name, opened: mode is of bytes, and not known when it is compiled."""
    if isinstance(file, _BinaryBase):
        return file
    raw = io.FileIO(file, mode)
    return io.BufferedReader(raw) if "r" in mode else io.BufferedWriter(raw)


def check_text(mode: str, encoding: str | None, errors: str | None, newline: str | None, quote: str) -> bool:
    """Whether an open() with these arguments gives a file of text."""
    if "t" in mode:
        if "b" in mode:
            raise ValueError(f"Invalid mode: {mode!r}")
        return True
    if encoding is not None:
        raise ValueError(f"Argument {quote}encoding{quote} not supported in binary mode")
    if errors is not None:
        raise ValueError(f"Argument {quote}errors{quote} not supported in binary mode")
    if newline is not None:
        raise ValueError(f"Argument {quote}newline{quote} not supported in binary mode")
    return False


def as_text(file: "CompressedFile", encoding: str | None, errors: str | None, newline: str | None) -> io.TextIOWrapper:
    """The file as one of text; it is closed where that is refused, as nothing else holds it."""
    try:
        return io.TextIOWrapper(file, encoding, errors, newline)
    except BaseException:
        file.close()
        raise


class Decoder:
    """A module's decompressor, of one stream, for a DecompressReader."""

    def decompress(self, data: bytes, max_length: int) -> bytes:
        raise NotImplementedError()

    def ended(self) -> bool:
        raise NotImplementedError()

    def needs_input(self) -> bool:
        raise NotImplementedError()

    def unused_data(self) -> bytes:
        raise NotImplementedError()

    def another(self) -> "Decoder":
        """a new one, for the stream after this one's"""
        raise NotImplementedError()

    def follows(self, data: bytes, max_length: int) -> bytes | None:
        """decompress() of what follows another stream: None where it is no stream, and is ignored"""
        return self.decompress(data, max_length)


class DecompressReader:
    """The bytes of a compressed file, which may be several streams, from one after the other."""

    # _data[_at:] is decompressed and not read yet; _end, how much was decompressed: the position after _data

    def __init__(self, fp: _BinaryBase, decoder: Decoder) -> None:
        self._fp = fp
        self._decoder = decoder
        self._finished = False
        self._end = 0
        self._size = -1   # of all that is decompressed, once it is known
        self._data = b""
        self._at = 0

    def more(self, size: int) -> bytes:
        """At most size bytes (-1: any number, never 0) from the streams; none at the end of the last."""
        if self._finished:
            return b""
        while True:
            if self._decoder.ended():
                raw = self._decoder.unused_data()
                if not raw:
                    raw = self._fp.read(io.DEFAULT_BUFFER_SIZE)
                if not raw:
                    break
                self._decoder = self._decoder.another()
                following = self._decoder.follows(raw, size)
                if following is None:
                    break   # (what trails is no stream: ignored)
                data = following
            else:
                raw = b""
                if self._decoder.needs_input():
                    raw = self._fp.read(io.DEFAULT_BUFFER_SIZE)
                    if not raw:
                        raise end_of_file()
                data = self._decoder.decompress(raw, size)
            if data:
                self._end += len(data)
                return data
        self._finished = True
        self._size = self._end
        return b""

    def rewind(self) -> None:
        self._fp.seek(0)
        self._finished = False
        self._end = 0
        self._decoder = self._decoder.another()

    # the buffer

    def _fill(self) -> bool:
        """More bytes ahead, after the ones there; False at the end."""
        more = self.more(io.DEFAULT_BUFFER_SIZE)
        if not more:
            return False
        self._data = self._data[self._at :] + more if self._at < len(self._data) else more
        self._at = 0
        return True

    def _next(self, n: int) -> bytes:
        out = self._data[self._at : self._at + n]
        self._at += len(out)
        return out

    def read(self, size: int) -> bytes:
        if size < -1:
            raise ValueError("read length must be non-negative or -1")
        have = len(self._data) - self._at
        if 0 <= size <= have:
            return self._next(size)
        parts: list[bytes] = [self._next(have)] if have else []
        self._data = b""
        self._at = 0
        while size < 0 or have < size:
            more = self.more(-1 if size < 0 else max(size - have, io.DEFAULT_BUFFER_SIZE))
            if not more:
                break
            if 0 <= size < have + len(more):
                self._data = more
                more = self._next(size - have)
            parts.append(more)
            have += len(more)
        return b"".join(parts)

    def read1(self, size: int) -> bytes:
        if size == 0:
            return b""
        if self._at >= len(self._data):
            return self.more(size)
        return self._next(size)

    def peek(self) -> bytes:
        if self._at >= len(self._data):
            self._fill()
        return self._data[self._at :]

    def readline(self, limit: int) -> bytes:
        parts: list[bytes] = []
        left = limit
        while True:
            end = self._data.find(b"\n", self._at) + 1
            stop = end if end > 0 else len(self._data)
            if limit >= 0:
                stop = min(stop, self._at + left)
            part = self._data[self._at : stop]
            self._at = stop
            left -= len(part)
            parts.append(part)
            if (end > 0 and stop == end) or (limit >= 0 and left == 0) or not self._fill():
                return b"".join(parts) if len(parts) > 1 else part

    def tell(self) -> int:
        return self._end - (len(self._data) - self._at)

    def seekable(self) -> bool:
        return self._fp.seekable()

    def seek(self, offset: int, whence: int) -> int:
        if whence < 0 or whence > 2:
            raise ValueError(f"whence value {whence} unsupported")
        if not self.seekable():
            raise io.UnsupportedOperation("File or stream is not seekable.")
        target = offset
        if whence == 1:
            target = self.tell() + offset
        elif whence == 2:
            if self._size < 0:
                while self.more(io.DEFAULT_BUFFER_SIZE):
                    self._data = b""
                    self._at = 0
            target = self._size + offset
        start = self._end - len(self._data)
        if start <= target <= self._end:
            self._at = target - start
            return target
        self._data = b""
        self._at = 0
        if target < self._end:
            self.rewind()
        while self._end < target:   # (read, and left)
            if not self.more(min(io.DEFAULT_BUFFER_SIZE, target - self._end)):
                break
        return self._end


def _finishing(file: "CompressedFile") -> Iterator[None]:
    # (suspended in its try as long as the file is held: the collector closes it, as any generator dropped there)
    try:
        yield
    finally:
        file.close()


class CompressedFile(io.BufferedIOBase):
    """GzipFile, BZ2File, LZMAFile and ZstdFile: a file of bytes over the compressed one, _fp."""

    def __init__(self, fp: _BinaryBase, owned: bool) -> None:
        super().__init__()
        self._fp = fp
        self._owned = owned   # (opened here by its name: closed with this one)
        self._snk_reader: DecompressReader | None = None
        self._written = 0
        self._wrote = False   # (once it is closed: what it was open for)
        self._finisher: Iterator[None] | None = None

    def _snk_finish_when_dropped(self) -> None:
        """what the __init__() of a file to write ends with: one let go of without a close() is closed by the collection
        that finds it, or at the program's end, so that the end of its stream is written"""
        self._finisher = _finishing(self)
        next(self._finisher)

    def _snk_abandon(self) -> None:
        """closed, with nothing more written: what __init__() does before it raises"""
        self._closed = True
        if self._owned:
            self._fp.close()

    # what each writes

    def _snk_packed(self, data: bytes) -> bytes:
        raise NotImplementedError()

    def _snk_rest(self) -> bytes:
        """the end of the stream"""
        raise NotImplementedError()

    def _check_not_closed(self) -> None:
        if self._closed:
            raise ValueError("I/O operation on closed file")

    def _snk_reading(self) -> DecompressReader:
        self._check_not_closed()
        reader = self._snk_reader
        if reader is None:
            raise io.UnsupportedOperation("File not open for reading")
        return reader

    def close(self) -> None:
        """Flush and close the file.

        May be called more than once without error. Once the file is
        closed, any other operation on it will raise a ValueError.
        """
        if self._closed:
            return
        self._closed = True
        self._finisher = None
        self._wrote = self._snk_reader is None
        try:
            if self._snk_reader is None:
                self._fp.write(self._snk_rest())
        finally:
            self._snk_reader = None
            if self._owned:
                self._fp.close()

    @property
    def name(self) -> str:
        self._check_not_closed()
        fp = self._fp
        if isinstance(fp, io.BufferedFile):
            return fp.name
        if isinstance(fp, io.FileIO):
            return fp.name
        raise AttributeError("'_io.BytesIO' object has no attribute 'name'")

    @property
    def mode(self) -> str:
        return "wb" if self._wrote or (self._snk_reader is None and not self._closed) else "rb"

    def fileno(self) -> int:
        """Return the file descriptor for the underlying file."""
        self._check_not_closed()
        return self._fp.fileno()

    def seekable(self) -> bool:
        """Return whether the file supports seeking."""
        if not self.readable():
            return False
        return self._snk_reading().seekable()

    def readable(self) -> bool:
        """Return whether the file was opened for reading."""
        self._check_not_closed()
        return self._snk_reader is not None

    def writable(self) -> bool:
        """Return whether the file was opened for writing."""
        self._check_not_closed()
        return self._snk_reader is None

    def peek(self, size: int = -1, /) -> bytes:
        """Return buffered data without advancing the file position.

        Always returns at least one byte of data, unless at EOF.
        The exact number of bytes returned is unspecified.
        """
        return self._snk_reading().peek()

    def read(self, size: int | None = -1) -> bytes:
        """Read up to size uncompressed bytes from the file.

        If size is negative or omitted, read until EOF is reached.
        Returns b"" if the file is already at EOF.
        """
        return self._snk_reading().read(-1 if size is None else size)

    def read1(self, size: int | None = -1) -> bytes:
        """Read up to size uncompressed bytes, while trying to avoid
        making multiple reads from the underlying stream. Reads up to a
        buffer's worth of data if size is negative.

        Returns b"" if the file is at EOF.
        """
        reader = self._snk_reading()
        return reader.read1(io.DEFAULT_BUFFER_SIZE if size is None or size < 0 else size)

    def readline(self, size: int | None = -1) -> bytes:
        """Read a line of uncompressed bytes from the file.

        The terminating newline (if present) is retained. If size is
        non-negative, no more than size bytes will be read (in which
        case the line may be incomplete). Returns b'' if already at EOF.
        """
        return self._snk_reading().readline(-1 if size is None else size)

    def write(self, data: bytes) -> int:
        """Write a bytes object to the file.

        Returns the number of uncompressed bytes written, which is
        always the length of data in bytes. Note that due to buffering,
        the file on disk may not reflect the data written until close()
        is called.
        """
        self._check_not_closed()
        if self._snk_reader is not None:
            raise io.UnsupportedOperation("File not open for writing")
        self._fp.write(self._snk_packed(data))
        self._written += len(data)
        return len(data)

    def flush(self) -> None:
        self._check_closed()

    def seek(self, offset: int, whence: int = 0) -> int:
        """Change the file position.

        The new position is specified by offset, relative to the
        position indicated by whence. Possible values for whence are:

            0: start of stream (default): offset must not be negative
            1: current stream position
            2: end of stream; offset must not be positive

        Returns the new file position.

        Note that seeking is emulated, so depending on the parameters,
        this operation may be extremely slow.
        """
        self._check_not_closed()
        reader = self._snk_reader
        if reader is None:
            raise io.UnsupportedOperation("Seeking is only supported on files open for reading")
        if not reader.seekable():
            raise io.UnsupportedOperation("The underlying file object does not support seeking")
        return reader.seek(offset, whence)

    def tell(self) -> int:
        """Return the current file position."""
        self._check_not_closed()
        reader = self._snk_reader
        return self._written if reader is None else reader.tell()
