# SPDX-License-Identifier: MIT AND PSF-2.0
"""Functions that read and write gzipped files.

The user of the file doesn't have to worry about the compression,
but random access is not allowed.

Snakehead: the file class and open(), over _gzip, which has the rest. A file is named by a str or a PathLike, or is
a file of bytes of io's. Not there: the command line.

This is CPython 3.14's Lib/gzip.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; what the file classes share is in compression/_streams.py; what
is written waits in a list, and not in an io.BufferedWriter; integer arithmetic for struct's functions.
"""

import io
import os
import struct
import time
import zlib
from errno import EBADF
from io import _BinaryBase
from typing import Literal, TypeAlias, overload

from _gzip import BadGzipFile, compress, decompress
from compression._streams import CompressedFile, DecompressReader, Decoder, as_text, check_text, end_of_file, underlying
from snakehead_files import PathLike

__all__ = ["BadGzipFile", "GzipFile", "open", "compress", "decompress"]


def _number(data: bytes) -> int:
    """Two or four bytes as an int, the lowest first."""
    return int.from_bytes(data, "little")


class _DeflateDecoder(Decoder):
    def __init__(self) -> None:
        self._stream = zlib._ZlibDecompressor(wbits=-zlib.MAX_WBITS)

    def decompress(self, data: bytes, max_length: int) -> bytes:
        return self._stream.decompress(data, max_length)

    def ended(self) -> bool:
        return self._stream.eof

    def needs_input(self) -> bool:
        return self._stream.needs_input

    def unused_data(self) -> bytes:
        return self._stream.unused_data

    def another(self) -> Decoder:
        return _DeflateDecoder()


class _GzipReader(DecompressReader):
    """The members of a gzip file, each with its header, its checksum and its length."""

    # _held[_from:]: bytes of the file read past what the decompressor took

    def __init__(self, fp: _BinaryBase) -> None:
        super().__init__(fp, _DeflateDecoder())
        self._held = b""
        self._from = 0
        self._new_member = True
        self._crc = 0
        self._length = 0
        self.last_mtime: int | None = None

    def _take(self, n: int) -> bytes:
        """At most n bytes of the file."""
        if self._from < len(self._held):
            out = self._held[self._from : self._from + n]
            self._from += len(out)
            return out
        return self._fp.read(n)

    def _exactly(self, n: int) -> bytes:
        data = self._take(n)
        while len(data) < n:
            more = self._take(n - len(data))
            if not more:
                raise end_of_file()
            data += more
        return data

    def _skip_text(self) -> None:
        """past a null-terminated string"""
        while True:
            c = self._take(1)
            if not c or c == b"\0":
                return

    def _read_header(self) -> bool:
        """Read a gzip header, to its end; False where the file ends before it."""
        magic = self._take(2)
        if not magic:
            return False
        if magic != b"\037\213":
            raise BadGzipFile(f"Not a gzipped file ({magic!r})")
        head = self._exactly(8)
        if head[0] != 8:
            raise BadGzipFile("Unknown compression method")
        flag = head[1]
        if flag & 4:
            # Read & discard the extra field, if present
            self._exactly(_number(self._exactly(2)))
        if flag & 8:
            self._skip_text()   # the filename
        if flag & 16:
            self._skip_text()   # a comment
        if flag & 2:
            self._exactly(2)   # Read & discard the 16-bit header CRC
        self.last_mtime = _number(head[2:6])
        return True

    def _read_eof(self) -> None:
        # We've read to the end of the file
        # We check that the computed CRC and size of the
        # uncompressed data matches the stored values.  Note that the size
        # stored is the true file size mod 2**32.
        crc = _number(self._exactly(4))
        length = _number(self._exactly(4))
        if crc != self._crc:
            raise BadGzipFile(f"CRC check failed {hex(crc)} != {hex(self._crc)}")
        if length != self._length & 0xFFFFFFFF:
            raise BadGzipFile("Incorrect length of data produced")
        # Gzip files can be padded with zeroes and still have archives.
        # Consume all zero bytes and set the file position to the first
        # non-zero byte. See http://www.gzip.org/#faq8
        c = b"\0"
        while c == b"\0":
            c = self._take(1)
        if c:
            self._held = c + self._held[self._from :]
            self._from = 0

    def more(self, size: int) -> bytes:
        while True:
            if self._decoder.ended():
                # Ending case: we've come to the end of a member in the file,
                # so finish up this member, and read a new gzip header.
                self._read_eof()
                self._new_member = True
                self._decoder = self._decoder.another()
            if self._new_member:
                # If the _new_member flag is set, we have to
                # jump to the next member, if there is one.
                self._crc = 0
                self._length = 0
                if not self._read_header():
                    self._size = self._end
                    return b""
                self._new_member = False
            raw = self._take(io.DEFAULT_BUFFER_SIZE) if self._decoder.needs_input() else b""
            data = self._decoder.decompress(raw, size)
            unused = self._decoder.unused_data()
            if unused:
                self._held = unused + self._held[self._from :]
                self._from = 0
            if data:
                break
            if not raw:
                raise end_of_file()
        self._crc = zlib.crc32(data, self._crc)
        self._length += len(data)
        self._end += len(data)
        return data

    def rewind(self) -> None:
        super().rewind()
        self._held = b""
        self._from = 0
        self._new_member = True


class GzipFile(CompressedFile):
    """The GzipFile class simulates most of the methods of a file object with
    the exception of the truncate() method.

    This class only supports opening files in binary mode.  If you need to
    open a compressed file in text mode, use the gzip.open() function.
    """

    # What is written waits in _waiting, _waits bytes of it, until there is this much.
    _ENOUGH = 131072

    def __init__(self, filename: str | PathLike | None = None, mode: str | None = None, compresslevel: int = 9,
                 fileobj: _BinaryBase | None = None, mtime: float | None = None) -> None:
        """Constructor for the GzipFile class.

        At least one of fileobj and filename must be given a
        non-trivial value.

        The new class instance is based on fileobj, which can be a regular
        file, an io.BytesIO object, or any other object which simulates
        a file.  It defaults to None, in which case filename is opened to
        provide a file object.

        When fileobj is not None, the filename argument is only used to be
        included in the gzip file header, which may include the original
        filename of the uncompressed file.  It defaults to the filename of
        fileobj, if discernible; otherwise, it defaults to the empty string,
        and in this case the original filename is not included in the
        header.

        The mode argument can be any of 'r', 'rb', 'a', 'ab', 'w', 'wb',
        'x', or 'xb' depending on whether the file will be read or written.
        The default is the mode of fileobj if discernible; otherwise, the
        default is 'rb'.  A mode of 'r' is equivalent to one of 'rb', and
        similarly for 'w' and 'wb', 'a' and 'ab', and 'x' and 'xb'.

        The compresslevel argument is an integer from 0 to 9 controlling
        the level of compression; 1 is fastest and produces the least
        compression, and 9 is slowest and produces the most compression.
        0 is no compression at all. The default is 9.

        The optional mtime argument is the timestamp requested by gzip.
        The time is in Unix format, i.e., seconds since 00:00:00 UTC,
        January 1, 1970.  If mtime is omitted or None, the current time
        is used.  Use mtime = 0 to generate a compressed stream that does
        not depend on creation time.
        """
        if mode is not None and ("t" in mode or "U" in mode):
            raise ValueError(f"Invalid mode: {mode!r}")
        kind = "rb"
        if mode:
            kind = mode if "b" in mode else mode + "b"
        elif isinstance(fileobj, io.BufferedFile):
            kind = fileobj.mode
        name = ""
        if filename is not None:
            name = os.fspath(filename)
        elif isinstance(fileobj, io.BufferedFile):
            name = fileobj.name
        if fileobj is None and filename is None:
            raise TypeError("expected str, bytes or os.PathLike object, not NoneType")
        if kind[0] not in "rwax":
            raise ValueError(f"invalid mode: {kind!r}")
        deflate: zlib._Compress | None = None
        if kind[0] != "r":
            deflate = zlib.compressobj(compresslevel, zlib.DEFLATED, -zlib.MAX_WBITS, zlib.DEF_MEM_LEVEL, 0)
        super().__init__(underlying(name, kind) if fileobj is None else fileobj, fileobj is None)
        self._name = name
        self._writes = not kind.startswith("r")
        self._crc = 0
        self._waiting: list[bytes] = []
        self._waits = 0
        self._deflate: zlib._Compress | None = deflate
        self._gzip: _GzipReader | None = None if self._writes else _GzipReader(self._fp)
        self._snk_reader = self._gzip
        if self._writes:
            try:
                self._write_header(compresslevel, mtime)
            except (ValueError, OSError, struct.error):
                self._snk_abandon()
                raise
            self._snk_finish_when_dropped()

    def __enter__(self) -> "GzipFile":
        self._check_closed()
        return self

    def __repr__(self) -> str:
        return f"<gzip {self._name}>"

    @property
    def name(self) -> str:
        return self._name

    @property
    def mode(self) -> str:
        return "wb" if self._writes else "rb"

    @property
    def fileobj(self) -> _BinaryBase | None:
        return None if self._closed else self._fp

    @property
    def mtime(self) -> int | None:
        """Last modification time read from stream, or None"""
        return None if self._gzip is None else self._gzip.last_mtime

    def _write_header(self, compresslevel: int, mtime: float | None) -> None:
        # RFC 1952 requires the FNAME field to be Latin-1. Do not
        # include filenames that cannot be represented that way.
        try:
            name = os.path.basename(self._name).removesuffix(".gz").encode("latin-1")
        except UnicodeEncodeError:
            name = b""
        seconds = int(time.time()) if mtime is None else int(mtime)
        if not 0 <= seconds <= 0xFFFFFFFF:
            raise struct.error("'L' format requires 0 <= number <= 4294967295")
        effort = b"\2" if compresslevel == 9 else b"\4" if compresslevel == 1 else b"\0"
        self._fp.write(b"".join([b"\037\213\010", b"\10" if name else b"\0", seconds.to_bytes(4, "little"), effort, b"\xff",
                                 name + b"\0" if name else b""]))

    def _snk_packed(self, data: bytes) -> bytes:
        self._waiting.append(data)
        self._waits += len(data)
        return self._pack_waiting() if self._waits >= GzipFile._ENOUGH else b""

    def _pack_waiting(self) -> bytes:
        if self._deflate is None or not self._waits:
            return b""
        data = b"".join(self._waiting)
        self._waiting = []
        self._waits = 0
        self._crc = zlib.crc32(data, self._crc)
        return self._deflate.compress(data)

    def _snk_rest(self) -> bytes:
        packed = self._pack_waiting()
        end = b"" if self._deflate is None else self._deflate.flush()
        return b"".join([packed, end, self._crc.to_bytes(4, "little"), (self._written & 0xFFFFFFFF).to_bytes(4, "little")])

    def _check_read(self, caller: str) -> None:
        self._check_not_closed()
        if self._writes:
            raise OSError(EBADF, caller + "() on write-only GzipFile object")

    def write(self, data: bytes) -> int:
        self._check_not_closed()
        if not self._writes:
            raise OSError(EBADF, "write() on read-only GzipFile object")
        return super().write(data)

    def read(self, size: int | None = -1) -> bytes:
        self._check_read("read")
        return super().read(size)

    def read1(self, size: int | None = -1) -> bytes:
        """Implements BufferedIOBase.read1()

        Reads up to a buffer's worth of data if size is negative."""
        self._check_read("read1")
        return super().read1(size)

    def peek(self, n: int = -1, /) -> bytes:
        self._check_read("peek")
        return super().peek(n)

    def flush(self, zlib_mode: int = 2) -> None:
        self._check_not_closed()
        if self._deflate is not None:
            # Ensure the compressor's buffer is flushed (2: zlib.Z_SYNC_FLUSH)
            self._fp.write(self._pack_waiting() + self._deflate.flush(zlib_mode))
            self._fp.flush()

    def fileno(self) -> int:
        """Invoke the underlying file object's fileno() method.

        This will raise AttributeError if the underlying file object
        doesn't support fileno().
        """
        if self._closed:
            raise AttributeError("'NoneType' object has no attribute 'fileno'")
        return self._fp.fileno()

    def rewind(self) -> None:
        """Return the uncompressed stream file position indicator to the
        beginning of the file"""
        if self._writes:
            raise OSError("Can't rewind in write mode")
        self.seek(0)

    def readable(self) -> bool:
        return not self._writes

    def writable(self) -> bool:
        return self._writes

    def seekable(self) -> bool:
        return True

    def seek(self, offset: int, whence: int = 0) -> int:
        self._check_not_closed()
        if self._gzip is not None:
            return self._gzip.seek(offset, whence)
        if whence == 1:
            offset += self._written
        elif whence != 0:
            raise ValueError("Seek from end not supported")
        if offset < self._written:
            raise OSError("Negative seek in write mode")
        while self._written < offset:
            self.write(b"\0" * min(offset - self._written, GzipFile._ENOUGH))
        return self._written


_Bytes: TypeAlias = Literal["r", "rb", "w", "wb", "x", "xb", "a", "ab"]
_Text: TypeAlias = Literal["rt", "wt", "xt", "at"]


@overload
def open(filename: str | PathLike | _BinaryBase, mode: _Bytes = "rb", compresslevel: int = 9, encoding: None = None,
         errors: None = None, newline: None = None) -> GzipFile: ...
@overload
def open(filename: str | PathLike | _BinaryBase, mode: _Text, compresslevel: int = 9, encoding: str | None = None,
         errors: str | None = None, newline: str | None = None) -> io.TextIOWrapper: ...
def open(filename: str | PathLike | _BinaryBase, mode: str = "rb", compresslevel: int = 9, encoding: str | None = None,
         errors: str | None = None, newline: str | None = None) -> GzipFile | io.TextIOWrapper:
    """Open a gzip-compressed file in binary or text mode.

    The filename argument can be an actual filename (a str or bytes object),
    or an existing file object to read from or write to.

    The mode argument can be "r", "rb", "w", "wb", "x", "xb", "a" or "ab"
    for binary mode, or "rt", "wt", "xt" or "at" for text mode.  The default
    mode is "rb", and the default compresslevel is 9.

    For binary mode, this function is equivalent to the GzipFile
    constructor: GzipFile(filename, mode, compresslevel).  In this case,
    the encoding, errors and newline arguments must not be provided.

    For text mode, a GzipFile object is created, and wrapped in an
    io.TextIOWrapper instance with the specified encoding, error handling
    behavior, and line ending(s).
    """
    text = check_text(mode, encoding, errors, newline, "'")
    kind = mode.replace("t", "")
    if isinstance(filename, _BinaryBase):
        file = GzipFile(None, kind, compresslevel, filename)
    else:
        file = GzipFile(filename, kind, compresslevel)
    if text:
        return as_text(file, encoding, errors, newline)
    return file
