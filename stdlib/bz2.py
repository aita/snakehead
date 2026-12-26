# SPDX-License-Identifier: MIT AND PSF-2.0
"""Interface to the libbzip2 compression library.

This module provides a file interface, classes for incremental
(de)compression, and functions for one-shot (de)compression.

Snakehead: the file class and open(), over _bz2, which has the rest. A file is named by a str or a PathLike, or is
a file of bytes of io's.

This is CPython 3.14's Lib/bz2.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; what the file classes share is in compression/_streams.py.
"""

import io
from io import _BinaryBase
from typing import Literal, TypeAlias, overload

from _bz2 import (
    BZ2Compressor, BZ2Decompressor, compress, decompress,
)
from compression._streams import CompressedFile, DecompressReader, Decoder, as_text, check_text, underlying
from snakehead_files import PathLike

__all__ = ["BZ2File", "BZ2Compressor", "BZ2Decompressor", "open", "compress", "decompress"]


class _Bz2Decoder(Decoder):
    def __init__(self) -> None:
        self._stream = BZ2Decompressor()

    def decompress(self, data: bytes, max_length: int) -> bytes:
        return self._stream.decompress(data, max_length)

    def ended(self) -> bool:
        return self._stream.eof

    def needs_input(self) -> bool:
        return self._stream.needs_input

    def unused_data(self) -> bytes:
        return self._stream.unused_data

    def another(self) -> Decoder:
        return _Bz2Decoder()

    def follows(self, data: bytes, max_length: int) -> bytes | None:
        try:
            return self._stream.decompress(data, max_length)
        except OSError:
            return None


class BZ2File(CompressedFile):
    """A file object providing transparent bzip2 (de)compression.

    A BZ2File can act as a wrapper for an existing file object, or refer
    directly to a named file on disk.

    Note that BZ2File provides a *binary* file interface - data read is
    returned as bytes, and data to be written should be given as bytes.
    """

    def __init__(self, filename: str | PathLike | _BinaryBase, mode: str = "r", *, compresslevel: int = 9) -> None:
        """Open a bzip2-compressed file.

        If filename is a str, bytes, or PathLike object, it gives the
        name of the file to be opened. Otherwise, it should be a file
        object, which will be used to read or write the compressed data.

        mode can be 'r' for reading (default), 'w' for (over)writing,
        'x' for creating exclusively, or 'a' for appending. These can
        equivalently be given as 'rb', 'wb', 'xb', and 'ab'.

        If mode is 'w', 'x' or 'a', compresslevel can be a number between 1
        and 9 specifying the level of compression: 1 produces the least
        compression, and 9 (default) produces the most compression.

        If mode is 'r', the input file may be the concatenation of
        multiple compressed streams.
        """
        if not 1 <= compresslevel <= 9:
            raise ValueError("compresslevel must be between 1 and 9")
        if mode not in ("", "r", "rb", "w", "wb", "x", "xb", "a", "ab"):
            raise ValueError(f"Invalid mode: {mode!r}")
        super().__init__(underlying(filename, (mode[:1] or "r") + "b"), not isinstance(filename, _BinaryBase))
        self._compressor: BZ2Compressor | None = None
        if mode in ("", "r", "rb"):
            self._snk_reader = DecompressReader(self._fp, _Bz2Decoder())
        else:
            self._compressor = BZ2Compressor(compresslevel)
            self._snk_finish_when_dropped()

    def __enter__(self) -> "BZ2File":
        self._check_closed()
        return self

    def _snk_packed(self, data: bytes) -> bytes:
        return b"" if self._compressor is None else self._compressor.compress(data)

    def _snk_rest(self) -> bytes:
        return b"" if self._compressor is None else self._compressor.flush()

    def readline(self, size: int | None = -1) -> bytes:
        """Read a line of uncompressed bytes from the file.

        The terminating newline (if present) is retained. If size is
        non-negative, no more than size bytes will be read (in which
        case the line may be incomplete). Returns b'' if already at EOF.
        """
        if size is None:
            raise TypeError("Integer argument expected")
        return super().readline(size)

    def readlines(self, size: int | None = -1) -> list[bytes]:
        """Read a list of lines of uncompressed bytes from the file.

        size can be specified to control the number of lines read: no
        further lines will be read once the total size of the lines read
        so far equals or exceeds size.
        """
        if size is None:
            raise TypeError("Integer argument expected")
        return super().readlines(size)


_Bytes: TypeAlias = Literal["r", "rb", "w", "wb", "x", "xb", "a", "ab"]
_Text: TypeAlias = Literal["rt", "wt", "xt", "at"]


@overload
def open(filename: str | PathLike | _BinaryBase, mode: _Bytes = "rb", compresslevel: int = 9, encoding: None = None,
         errors: None = None, newline: None = None) -> BZ2File: ...
@overload
def open(filename: str | PathLike | _BinaryBase, mode: _Text, compresslevel: int = 9, encoding: str | None = None,
         errors: str | None = None, newline: str | None = None) -> io.TextIOWrapper: ...
def open(filename: str | PathLike | _BinaryBase, mode: str = "rb", compresslevel: int = 9, encoding: str | None = None,
         errors: str | None = None, newline: str | None = None) -> BZ2File | io.TextIOWrapper:
    """Open a bzip2-compressed file in binary or text mode.

    The filename argument can be an actual filename (a str, bytes, or
    PathLike object), or an existing file object to read from or write
    to.

    The mode argument can be "r", "rb", "w", "wb", "x", "xb", "a" or
    "ab" for binary mode, or "rt", "wt", "xt" or "at" for text mode.
    The default mode is "rb", and the default compresslevel is 9.

    For binary mode, this function is equivalent to the BZ2File
    constructor: BZ2File(filename, mode, compresslevel). In this case,
    the encoding, errors and newline arguments must not be provided.

    For text mode, a BZ2File object is created, and wrapped in an
    io.TextIOWrapper instance with the specified encoding, error
    handling behavior, and line ending(s).
    """
    text = check_text(mode, encoding, errors, newline, "'")
    file = BZ2File(filename, mode.replace("t", ""), compresslevel=compresslevel)
    if text:
        return as_text(file, encoding, errors, newline)
    return file
