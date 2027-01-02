# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Python bindings to the Zstandard (zstd) compression library (RFC-8878).

Snakehead: the file class and open(), over _zstd, which has the rest. A file is named by a str or a PathLike, or is
a file of bytes of io's.

This is CPython 3.14's Lib/compression/zstd/_zstdfile.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; what the file classes share is in compression/_streams.py.
"""

import io
from io import _BinaryBase
from typing import Any, ClassVar, Literal, TypeAlias, overload

from _zstd import (
    COMPRESSION_LEVEL_DEFAULT, CompressionParameter, DecompressionParameter, FrameInfo, Strategy,
    ZstdCompressor, ZstdDecompressor, ZstdDict, ZstdError, compress, decompress, finalize_dict,
    get_frame_info, get_frame_size, train_dict, zstd_version, zstd_version_info,
)
from compression._streams import CompressedFile, DecompressReader, Decoder, as_text, check_text, underlying
from snakehead_files import PathLike

__all__ = [
    "COMPRESSION_LEVEL_DEFAULT", "compress", "CompressionParameter", "decompress",
    "DecompressionParameter", "finalize_dict", "get_frame_info", "Strategy", "train_dict", "open",
    "ZstdFile", "get_frame_size", "zstd_version", "zstd_version_info", "ZstdCompressor",
    "ZstdDecompressor", "ZstdDict", "ZstdError", "FrameInfo",
]


class _ZstdDecoder(Decoder):
    def __init__(self, zstd_dict: Any, options: dict[int, int] | None) -> None:
        self._snk_zstd_dict: Any = zstd_dict
        self._snk_options: dict[int, int] | None = options
        self._snk_stream: ZstdDecompressor = ZstdDecompressor(zstd_dict, options)

    def decompress(self, data: bytes, max_length: int) -> bytes:
        return self._snk_stream.decompress(data, max_length)

    def ended(self) -> bool:
        return self._snk_stream.eof

    def needs_input(self) -> bool:
        return self._snk_stream.needs_input

    def unused_data(self) -> bytes:
        return self._snk_stream.unused_data

    def another(self) -> Decoder:
        return _ZstdDecoder(self._snk_zstd_dict, self._snk_options)


class ZstdFile(CompressedFile):
    """A file-like object providing transparent Zstandard (de)compression.

    A ZstdFile can act as a wrapper for an existing file object, or refer
    directly to a named file on disk.

    ZstdFile provides a *binary* file interface. Data is read and returned as
    bytes, and may only be written to objects that support the Buffer Protocol.
    """

    FLUSH_BLOCK: ClassVar[int] = 1
    FLUSH_FRAME: ClassVar[int] = 2

    def __init__(self, file: str | PathLike | _BinaryBase, /, mode: str = "r", *, level: int | None = None,
                 options: dict[int, int] | None = None, zstd_dict: Any = None) -> None:
        """Open a Zstandard compressed file in binary mode.

        *file* can be either an file-like object, or a file name to open.

        *mode* can be 'r' for reading (default), 'w' for (over)writing, 'x'
        for creating exclusively, or 'a' for appending.  These can
        equivalently be given as 'rb', 'wb', 'xb' and 'ab' respectively.

        *level* is an optional int specifying the compression level to use,
        or COMPRESSION_LEVEL_DEFAULT if not given.

        *options* is an optional dict for advanced compression parameters.
        See CompressionParameter and DecompressionParameter for the possible
        options.

        *zstd_dict* is an optional ZstdDict object, a pre-trained Zstandard
        dictionary. See train_dict() to train ZstdDict on sample data.
        """
        kind = mode.removesuffix("b")
        compressor: ZstdCompressor | None = None
        if kind == "r":
            if level is not None:
                raise TypeError("level is illegal in read mode")
        elif kind in ("w", "a", "x"):
            compressor = ZstdCompressor(level, options, zstd_dict)
        else:
            raise ValueError(f"Invalid mode: {kind!r}")
        super().__init__(underlying(file, kind + "b"), not isinstance(file, _BinaryBase))
        self._compressor: ZstdCompressor | None = compressor
        if compressor is None:
            try:
                self._snk_reader = DecompressReader(self._fp, _ZstdDecoder(zstd_dict, options))
            except (ValueError, ZstdError, TypeError, OverflowError):
                self._snk_abandon()
                raise
        else:
            self._snk_finish_when_dropped()

    def __enter__(self) -> "ZstdFile":
        if self.closed:
            raise ValueError("I/O operation on closed file.")
        return self

    def _snk_packed(self, data: bytes) -> bytes:
        return b"" if self._compressor is None else self._compressor.compress(data)

    def _snk_rest(self) -> bytes:
        c = self._compressor
        return b"" if c is None or c.last_mode == 2 else c.flush(2)

    @property
    def mode(self) -> str:
        return "wb" if self._snk_reader is None and not self.closed else "rb"

    def seek(self, offset: int, whence: int = 0) -> int:
        return self._snk_reading().seek(offset, whence)

    def flush(self, mode: int = 1) -> None:
        """Flush remaining data to the underlying stream.

        The mode argument can be FLUSH_BLOCK or FLUSH_FRAME. Abuse of this
        method will reduce compression ratio, use it only when necessary.

        If the program is interrupted afterwards, all data can be recovered.
        To ensure saving to disk, also need to use os.fsync(fd).

        This method does nothing in reading mode.
        """
        c = self._compressor
        if c is None:
            return
        self._check_not_closed()
        if mode != 1 and mode != 2:
            raise ValueError("Invalid mode argument, expected either ZstdFile.FLUSH_FRAME or ZstdFile.FLUSH_BLOCK")
        if c.last_mode == mode:
            return
        self._fp.write(c.flush(mode))
        self._fp.flush()


_Bytes: TypeAlias = Literal["r", "rb", "w", "wb", "x", "xb", "a", "ab"]
_Text: TypeAlias = Literal["rt", "wt", "xt", "at"]


@overload
def open(file: str | PathLike | _BinaryBase, /, mode: _Bytes = "rb", *, level: int | None = None,
         options: dict[int, int] | None = None, zstd_dict: Any = None, encoding: None = None,
         errors: None = None, newline: None = None) -> ZstdFile: ...
@overload
def open(file: str | PathLike | _BinaryBase, /, mode: _Text, *, level: int | None = None,
         options: dict[int, int] | None = None, zstd_dict: Any = None, encoding: str | None = None,
         errors: str | None = None, newline: str | None = None) -> io.TextIOWrapper: ...
def open(file: str | PathLike | _BinaryBase, /, mode: str = "rb", *, level: int | None = None,
         options: dict[int, int] | None = None, zstd_dict: Any = None, encoding: str | None = None,
         errors: str | None = None, newline: str | None = None) -> ZstdFile | io.TextIOWrapper:
    """Open a Zstandard compressed file in binary or text mode.

    file can be either a file name (given as a str, bytes, or PathLike
    object), in which case the named file is opened, or it can be
    an existing file object to read from or write to.

    The mode parameter can be 'r', 'rb' (default), 'w', 'wb', 'x', 'xb',
    'a', 'ab' for binary mode, or 'rt', 'wt', 'xt', 'at' for text mode.

    The level, options, and zstd_dict parameters specify the settings the
    same as ZstdFile.

    When using read mode (decompression), the options parameter is a dict
    representing advanced decompression options.  The level parameter is not
    supported in this case.  When using write mode (compression), only one
    of level, an int representing the compression level, or options, a dict
    representing advanced compression options, may be passed.  In both
    modes, zstd_dict is a ZstdDict instance containing a trained Zstandard
    dictionary.

    For binary mode, this function is equivalent to the ZstdFile
    constructor: ZstdFile(filename, mode, ...).  In this case, the encoding,
    errors and newline parameters must not be provided.

    For text mode, an ZstdFile object is created, and wrapped in an
    io.TextIOWrapper instance with the specified encoding, error handling
    behavior, and line ending(s).
    """
    text = check_text(mode, encoding, errors, newline, '"')
    binary = ZstdFile(file, mode.replace("t", ""), level=level, options=options, zstd_dict=zstd_dict)
    if text:
        return as_text(binary, encoding, errors, newline)
    return binary
