# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Interface to the liblzma compression library.

This module provides a class for reading and writing compressed files,
classes for incremental (de)compression, and convenience functions for
one-shot (de)compression.

These classes and functions support both the XZ and legacy LZMA
container formats, as well as raw compressed data streams.

Snakehead: the file class and open(), over _lzma, which has the rest. A file is named by a str or a PathLike, or is
a file of bytes of io's; filters are a list[Any] of dicts.

This is CPython 3.14's Lib/lzma.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; what the file classes share is in compression/_streams.py.
"""

import io
from io import _BinaryBase
from typing import Any, Literal, TypeAlias, overload

from _lzma import (
    CHECK_CRC32, CHECK_CRC64, CHECK_ID_MAX, CHECK_NONE, CHECK_SHA256, CHECK_UNKNOWN, FILTER_ARM,
    FILTER_ARMTHUMB, FILTER_DELTA, FILTER_IA64, FILTER_LZMA1, FILTER_LZMA2, FILTER_POWERPC, FILTER_SPARC,
    FILTER_X86, FORMAT_ALONE, FORMAT_AUTO, FORMAT_RAW, FORMAT_XZ, LZMACompressor, LZMADecompressor,
    LZMAError, MF_BT2, MF_BT3, MF_BT4, MF_HC3, MF_HC4, MODE_FAST, MODE_NORMAL, PRESET_DEFAULT,
    PRESET_EXTREME, compress, decompress, is_check_supported,
)
from compression._streams import CompressedFile, DecompressReader, Decoder, as_text, check_text, underlying
from snakehead_files import PathLike

__all__ = [
    "CHECK_NONE", "CHECK_CRC32", "CHECK_CRC64", "CHECK_SHA256", "CHECK_ID_MAX", "CHECK_UNKNOWN",
    "FILTER_LZMA1", "FILTER_LZMA2", "FILTER_DELTA", "FILTER_X86", "FILTER_IA64", "FILTER_ARM",
    "FILTER_ARMTHUMB", "FILTER_POWERPC", "FILTER_SPARC", "FORMAT_AUTO", "FORMAT_XZ", "FORMAT_ALONE",
    "FORMAT_RAW", "MF_HC3", "MF_HC4", "MF_BT2", "MF_BT3", "MF_BT4", "MODE_FAST", "MODE_NORMAL",
    "PRESET_DEFAULT", "PRESET_EXTREME", "LZMACompressor", "LZMADecompressor", "LZMAFile", "LZMAError",
    "open", "compress", "decompress", "is_check_supported",
]


class _LzmaDecoder(Decoder):
    def __init__(self, format: int, filters: list[Any] | None) -> None:
        self._snk_format: int = format
        self._snk_filters: list[Any] | None = filters
        self._snk_stream: LZMADecompressor = LZMADecompressor(format, None, filters)

    def decompress(self, data: bytes, max_length: int) -> bytes:
        return self._snk_stream.decompress(data, max_length)

    def ended(self) -> bool:
        return self._snk_stream.eof

    def needs_input(self) -> bool:
        return self._snk_stream.needs_input

    def unused_data(self) -> bytes:
        return self._snk_stream.unused_data

    def another(self) -> Decoder:
        return _LzmaDecoder(self._snk_format, self._snk_filters)

    def follows(self, data: bytes, max_length: int) -> bytes | None:
        try:
            return self._snk_stream.decompress(data, max_length)
        except LZMAError:
            return None


class LZMAFile(CompressedFile):
    """A file object providing transparent LZMA (de)compression.

    An LZMAFile can act as a wrapper for an existing file object, or
    refer directly to a named file on disk.

    Note that LZMAFile provides a *binary* file interface - data read
    is returned as bytes, and data to be written must be given as bytes.
    """

    def __init__(self, filename: str | PathLike | _BinaryBase, mode: str = "r", *, format: int | None = None, check: int = -1,
                 preset: int | None = None, filters: list[Any] | None = None) -> None:
        """Open an LZMA-compressed file in binary mode.

        filename can be either an actual file name (given as a str,
        bytes, or PathLike object), in which case the named file is
        opened, or it can be an existing file object to read from or
        write to.

        mode can be "r" for reading (default), "w" for (over)writing,
        "x" for creating exclusively, or "a" for appending. These can
        equivalently be given as "rb", "wb", "xb" and "ab" respectively.

        format specifies the container format to use for the file.
        If mode is "r", this defaults to FORMAT_AUTO. Otherwise, the
        default is FORMAT_XZ.

        check specifies the integrity check to use. This argument can
        only be used when opening a file for writing. For FORMAT_XZ,
        the default is CHECK_CRC64. FORMAT_ALONE and FORMAT_RAW do not
        support integrity checks - for these formats, check must be
        omitted, or be CHECK_NONE.

        When opening a file for reading, the *preset* argument is not
        meaningful, and should be omitted. The *filters* argument should
        also be omitted, except when format is FORMAT_RAW (in which case
        it is required).

        When opening a file for writing, the settings used by the
        compressor can be specified either as a preset compression
        level (with the *preset* argument), or in detail as a custom
        filter chain (with the *filters* argument). For FORMAT_XZ and
        FORMAT_ALONE, the default is to use the PRESET_DEFAULT preset
        level. For FORMAT_RAW, the caller must always specify a filter
        chain; the raw compressor does not support preset compression
        levels.

        preset (if provided) should be an integer in the range 0-9,
        optionally OR-ed with the constant PRESET_EXTREME.

        filters (if provided) should be a sequence of dicts. Each dict
        should have an entry for "id" indicating ID of the filter, plus
        additional entries for options to the filter.
        """
        compressor: LZMACompressor | None = None
        decoder: _LzmaDecoder | None = None
        if mode == "r" or mode == "rb":
            if check != -1:
                raise ValueError("Cannot specify an integrity check when opening a file for reading")
            if preset is not None:
                raise ValueError("Cannot specify a preset compression level when opening a file for reading")
        elif mode in ("w", "wb", "a", "ab", "x", "xb"):
            compressor = LZMACompressor(FORMAT_XZ if format is None else format, check, preset, filters)
        else:
            raise ValueError(f"Invalid mode: {mode!r}")
        super().__init__(underlying(filename, mode[:1] + "b"), not isinstance(filename, _BinaryBase))
        self._compressor: LZMACompressor | None = compressor
        if compressor is None:
            try:
                decoder = _LzmaDecoder(FORMAT_AUTO if format is None else format, filters)
            except (ValueError, LZMAError, TypeError):
                self._snk_abandon()
                raise
            self._snk_reader = DecompressReader(self._fp, decoder)
        else:
            self._snk_finish_when_dropped()

    def __enter__(self) -> "LZMAFile":
        if self.closed:
            raise ValueError("I/O operation on closed file.")
        return self

    def _snk_packed(self, data: bytes) -> bytes:
        return b"" if self._compressor is None else self._compressor.compress(data)

    def _snk_rest(self) -> bytes:
        return b"" if self._compressor is None else self._compressor.flush()


_Bytes: TypeAlias = Literal["r", "rb", "w", "wb", "x", "xb", "a", "ab"]
_Text: TypeAlias = Literal["rt", "wt", "xt", "at"]


@overload
def open(filename: str | PathLike | _BinaryBase, mode: _Bytes = "rb", *, format: int | None = None, check: int = -1,
         preset: int | None = None, filters: list[Any] | None = None, encoding: None = None,
         errors: None = None, newline: None = None) -> LZMAFile: ...
@overload
def open(filename: str | PathLike | _BinaryBase, mode: _Text, *, format: int | None = None, check: int = -1,
         preset: int | None = None, filters: list[Any] | None = None, encoding: str | None = None,
         errors: str | None = None, newline: str | None = None) -> io.TextIOWrapper: ...
def open(filename: str | PathLike | _BinaryBase, mode: str = "rb", *, format: int | None = None, check: int = -1,
         preset: int | None = None, filters: list[Any] | None = None, encoding: str | None = None,
         errors: str | None = None, newline: str | None = None) -> LZMAFile | io.TextIOWrapper:
    """Open an LZMA-compressed file in binary or text mode.

    filename can be either an actual file name (given as a str, bytes,
    or PathLike object), in which case the named file is opened, or it
    can be an existing file object to read from or write to.

    The mode argument can be "r", "rb" (default), "w", "wb", "x", "xb",
    "a", or "ab" for binary mode, or "rt", "wt", "xt", or "at" for text
    mode.

    The format, check, preset and filters arguments specify the
    compression settings, as for LZMACompressor, LZMADecompressor and
    LZMAFile.

    For binary mode, this function is equivalent to the LZMAFile
    constructor: LZMAFile(filename, mode, ...). In this case, the
    encoding, errors and newline arguments must not be provided.

    For text mode, an LZMAFile object is created, and wrapped in an
    io.TextIOWrapper instance with the specified encoding, error
    handling behavior, and line ending(s).
    """
    text = check_text(mode, encoding, errors, newline, "'")
    file = LZMAFile(filename, mode.replace("t", ""), format=format, check=check, preset=preset, filters=filters)
    if text:
        return as_text(file, encoding, errors, newline)
    return file
