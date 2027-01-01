# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
# mypy: disable-error-code="empty-body"
"""Interface to the liblzma compression library.

This module provides classes for incremental (de)compression, and convenience functions for
one-shot (de)compression.

These classes and functions support both the XZ and legacy LZMA
container formats, as well as raw compressed data streams.

Snakehead: compress(), decompress(), LZMACompressor and LZMADecompressor, of bytes (bytes(b) of a bytearray b),
over the C library liblzma itself, which snakehead build links into a program that imports this module
(docs/design/native-libs.md; runtime/native/lzma.cpp calls it). Filters are a list[Any] of dicts. lzma is this module, with its
files (lzma.py) or without (nofiles/lzma.py).

This is CPython 3.14's Lib/lzma.py, and its Modules/_lzmamodule.c in Python over functions of the runtime's.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the files in lzma.py; the classes in Python; no functions for the properties of a filter alone.
"""

from typing import Any, Final

from snakehead import cpp

__all__ = [
    "CHECK_NONE", "CHECK_CRC32", "CHECK_CRC64", "CHECK_SHA256",
    "CHECK_ID_MAX", "CHECK_UNKNOWN",
    "FILTER_LZMA1", "FILTER_LZMA2", "FILTER_DELTA", "FILTER_X86", "FILTER_IA64",
    "FILTER_ARM", "FILTER_ARMTHUMB", "FILTER_POWERPC", "FILTER_SPARC",
    "FORMAT_AUTO", "FORMAT_XZ", "FORMAT_ALONE", "FORMAT_RAW",
    "MF_HC3", "MF_HC4", "MF_BT2", "MF_BT3", "MF_BT4",
    "MODE_FAST", "MODE_NORMAL", "PRESET_DEFAULT", "PRESET_EXTREME",

    "LZMACompressor", "LZMADecompressor", "LZMAError",
    "compress", "decompress", "is_check_supported",
]

FORMAT_AUTO: Final = 0
FORMAT_XZ: Final = 1
FORMAT_ALONE: Final = 2
FORMAT_RAW: Final = 3

CHECK_NONE: Final = 0
CHECK_CRC32: Final = 1
CHECK_CRC64: Final = 4
CHECK_SHA256: Final = 10
CHECK_ID_MAX: Final = 15
CHECK_UNKNOWN: Final = 16

FILTER_LZMA1: Final = 0x4000000000000001
FILTER_LZMA2: Final = 0x21
FILTER_DELTA: Final = 0x03
FILTER_X86: Final = 0x04
FILTER_POWERPC: Final = 0x05
FILTER_IA64: Final = 0x06
FILTER_ARM: Final = 0x07
FILTER_ARMTHUMB: Final = 0x08
FILTER_SPARC: Final = 0x09

MF_HC3: Final = 0x03
MF_HC4: Final = 0x04
MF_BT2: Final = 0x12
MF_BT3: Final = 0x13
MF_BT4: Final = 0x14

MODE_FAST: Final = 1
MODE_NORMAL: Final = 2

PRESET_DEFAULT: Final = 6
PRESET_EXTREME: Final = 0x80000000


class LZMAError(Exception):
    """Call to liblzma failed."""


# The runtime's (runtime/include/snakehead/native.hpp). An Any is a stream, or the reply of a call:
# what it made and how it went.


@cpp("snakehead::lzma::failure", allocates=None)
def _failure(reply: Any) -> int: ...


@cpp("snakehead::lzma::message", allocates=None)
def _message(reply: Any) -> str: ...


@cpp("snakehead::lzma::data", allocates=None)
def _data(reply: Any) -> bytes: ...


@cpp("snakehead::lzma::ended", allocates=None)
def _ended(reply: Any) -> bool: ...


@cpp("snakehead::lzma::left", allocates=None)
def _left(reply: Any) -> int: ...


@cpp("snakehead::lzma::made", allocates=None)
def _made(reply: Any) -> Any: ...


@cpp("snakehead::lzma::open_compress", raises=False, allocates="allocates a stream")
def _open_compress(format: int, check: int, preset: int, filters: bytes, chain: bool) -> Any: ...


@cpp("snakehead::lzma::open_decompress", raises=False, allocates="allocates a stream")
def _open_decompress(format: int, memlimit: int, filters: bytes) -> Any: ...


@cpp("snakehead::lzma::compress", waits=True, allocates="allocates bytes")
def _compress(stream: Any, data: bytes, finish: bool) -> Any: ...


@cpp("snakehead::lzma::decompress", waits=True, allocates="allocates bytes")
def _decompress(stream: Any, data: bytes, max_length: int) -> Any: ...


@cpp("snakehead::lzma::check", waits=True, allocates=None)
def _check_of(stream: Any) -> int: ...


@cpp("snakehead::lzma::is_check_supported", raises=False, allocates=None)
def _is_check_supported(check_id: int) -> bool: ...


def _raise(reply: Any) -> None:
    """raises what a call's reply says went wrong"""
    failure = _failure(reply)
    if failure == 1:
        raise LZMAError(_message(reply))
    if failure == 2:
        raise ValueError(_message(reply))
    if failure == 3:
        raise MemoryError()


def _unsigned(value: Any, bits: int, ctype: str) -> int:
    """a number the program gave, which liblzma takes as one of so many bits without a sign"""
    if not isinstance(value, int):
        raise TypeError(f"'{type(value).__name__}' object cannot be interpreted as an integer")
    if value < 0:
        raise ValueError("Cannot convert negative int")
    if value >> bits != 0:
        raise OverflowError("Python int too large for C " + ctype)
    return value


def _c_int(value: Any) -> int:
    if not isinstance(value, int):
        raise TypeError(f"'{type(value).__name__}' object cannot be interpreted as an integer")
    if value > 2147483647:
        raise OverflowError("signed integer is greater than maximum")
    if value < -2147483648:
        raise OverflowError("signed integer is less than minimum")
    return value


# The options of each kind of filter, in the order the runtime has them
_LZMA_OPTIONS = ("preset", "dict_size", "lc", "lp", "pb", "mode", "nice_len", "mf", "depth")
_DELTA_OPTIONS = ("dist",)
_BCJ_OPTIONS = ("start_offset",)
_WRONG = 1 << 9


def _options(filter_id: int) -> Any:
    if filter_id == FILTER_LZMA1 or filter_id == FILTER_LZMA2:
        return _LZMA_OPTIONS
    if filter_id == FILTER_DELTA:
        return _DELTA_OPTIONS
    if FILTER_X86 <= filter_id <= FILTER_SPARC:
        return _BCJ_OPTIONS
    raise ValueError(f"Invalid filter ID: {filter_id}")


def _packed(spec: Any) -> bytes:
    """a filter as the runtime takes it: its id, a bit for each option that is given, and the nine options"""
    if not isinstance(spec, dict):
        raise TypeError("Filter specifier must be a dict or dict-like object")
    if "id" not in spec:
        raise ValueError('Filter specifier must have an "id" entry')
    filter_id = _unsigned(spec["id"], 64, "lzma_vli")
    names = _options(filter_id)
    given = 0
    values = [0, 0, 0, 0, 0, 0, 0, 0, 0]
    known = 1
    for i, name in enumerate(names):
        if name in spec:
            known += 1
            given |= 1 << i
            value = spec[name]
            if name == "preset":
                values[i] = _unsigned(value, 32, "uint32_t")
            elif isinstance(value, int) and 0 <= value < 1 << 32:
                values[i] = value
            else:
                given |= _WRONG
    if known != len(spec):   # (a key that is no option of this filter's)
        given |= _WRONG
    return b"".join([n.to_bytes(8, "little") for n in [filter_id, given, *values]])


def _packed_chain(filters: list[Any]) -> bytes:
    if len(filters) > 4:
        raise ValueError("Too many filters - liblzma supports a maximum of 4")
    return b"".join([_packed(spec) for spec in filters])


class LZMACompressor:
    """LZMACompressor(format=FORMAT_XZ, check=-1, preset=None, filters=None)

    Create a compressor object for compressing data incrementally.

    format specifies the container format to use for the output. This can
    be FORMAT_XZ (default), FORMAT_ALONE, or FORMAT_RAW.

    check specifies the integrity check to use. For FORMAT_XZ, the default
    is CHECK_CRC64. FORMAT_ALONE and FORMAT_RAW do not support integrity
    checks; for these formats, check must be omitted, or be CHECK_NONE.

    The settings used by the compressor can be specified either as a
    preset compression level (with the 'preset' argument), or in detail
    as a custom filter chain (with the 'filters' argument). For FORMAT_XZ
    and FORMAT_ALONE, the default is to use the PRESET_DEFAULT preset
    level. For FORMAT_RAW, the caller must always specify a filter chain;
    the raw compressor does not support preset compression levels.

    preset (if provided) should be an integer in the range 0-9, optionally
    OR-ed with the constant PRESET_EXTREME.

    filters (if provided) should be a sequence of dicts. Each dict should
    have an entry for "id" indicating the ID of the filter, plus
    additional entries for options to the filter.

    For one-shot compression, use the compress() function instead.
    """

    def __init__(self, format: int = FORMAT_XZ, check: int = -1, preset: int | None = None,
                 filters: list[Any] | None = None) -> None:
        format = _c_int(format)
        check = _c_int(check)
        if format != FORMAT_XZ and check != -1 and check != CHECK_NONE:
            raise ValueError("Integrity checks are only supported by FORMAT_XZ")
        if preset is not None and filters is not None:
            raise ValueError("Cannot specify both preset and filter chain")
        level = PRESET_DEFAULT if preset is None else _unsigned(preset, 32, "uint32_t")
        if format != FORMAT_XZ and format != FORMAT_ALONE and format != FORMAT_RAW:
            raise ValueError(f"Invalid container format: {format}")
        if format == FORMAT_RAW and filters is None:
            raise ValueError("Must specify filters for FORMAT_RAW")
        chain = b"" if filters is None else _packed_chain(filters)
        reply = _open_compress(format, CHECK_CRC64 if check == -1 else check, level, chain, filters is not None)
        _raise(reply)
        self._snk_stream: Any = _made(reply)

    def compress(self, data: bytes, /) -> bytes:
        """Provide data to the compressor object.

        Returns a chunk of compressed data if possible, or b'' otherwise.

        When you have finished providing data to the compressor, call the
        flush() method to finish the compression process.
        """
        reply = _compress(self._snk_stream, data, False)
        _raise(reply)
        return _data(reply)

    def flush(self) -> bytes:
        """Finish the compression process.

        Returns the compressed data left in internal buffers.

        The compressor object may not be used after this method is called.
        """
        reply = _compress(self._snk_stream, b"", True)
        _raise(reply)
        return _data(reply)


class LZMADecompressor:
    """Create a decompressor object for decompressing data incrementally.

      format
        Specifies the container format of the input stream.  If this is
        FORMAT_AUTO (the default), the decompressor will automatically detect
        whether the input is FORMAT_XZ or FORMAT_ALONE.  Streams created with
        FORMAT_RAW cannot be autodetected.
      memlimit
        Limit the amount of memory used by the decompressor.  This will cause
        decompression to fail if the input cannot be decompressed within the
        given limit.
      filters
        A custom filter chain.  This argument is required for FORMAT_RAW, and
        not accepted with any other format.  When provided, this should be a
        sequence of dicts, each indicating the ID and options for a single
        filter.

    For one-shot decompression, use the decompress() function instead.
    """

    def __init__(self, format: int = FORMAT_AUTO, memlimit: int | None = None,
                 filters: list[Any] | None = None) -> None:
        format = _c_int(format)
        limit = -1
        if memlimit is not None:
            if format == FORMAT_RAW:
                raise ValueError("Cannot specify memory limit with FORMAT_RAW")
            limit = _unsigned(memlimit, 64, "uint64_t")
        if format == FORMAT_RAW and filters is None:
            raise ValueError("Must specify filters for FORMAT_RAW")
        if format != FORMAT_RAW and filters is not None:
            raise ValueError("Cannot specify filters except with FORMAT_RAW")
        if not FORMAT_AUTO <= format <= FORMAT_RAW:
            raise ValueError(f"Invalid container format: {format}")
        reply = _open_decompress(format, limit, b"" if filters is None else _packed_chain(filters))
        _raise(reply)
        self._snk_stream: Any = _made(reply)
        self._snk_input: bytes = b""
        self.check: int = _check_of(self._snk_stream)
        self.eof: bool = False
        self.needs_input: bool = True
        self.unused_data: bytes = b""

    def decompress(self, data: bytes, max_length: int = -1) -> bytes:
        """Decompress *data*, returning uncompressed data as bytes.

        If *max_length* is nonnegative, returns at most *max_length* bytes
        of decompressed data. If this limit is reached and further output
        can be produced, *self.needs_input* will be set to ``False``.  In
        this case, the next call to *decompress()* may provide *data* as b''
        to obtain more of the output.

        If all of the input data was decompressed and returned (either
        because this was less than *max_length* bytes, or because
        *max_length* was negative), *self.needs_input* will be set to True.

        Attempting to decompress data after the end of stream is reached
        raises an EOFError.  Any data found after the end of the stream is
        ignored and saved in the unused_data attribute.
        """
        if max_length > 9223372036854775807 or max_length < -9223372036854775808:
            raise OverflowError("Python int too large to convert to C ssize_t")
        if self.eof:
            raise EOFError("Already at end of stream")
        given = self._snk_input + data if self._snk_input else data
        self._snk_input = b""
        reply = _decompress(self._snk_stream, given, max_length)
        self.check = _check_of(self._snk_stream)
        _raise(reply)
        out = _data(reply)
        left = _left(reply)
        rest = given[len(given) - left:] if left else b""
        if _ended(reply):
            self.eof = True
            self.needs_input = False
            self.unused_data = rest
        else:
            self._snk_input = rest
            # (with the output full, liblzma may hold more of it)
            self.needs_input = not rest and len(out) != max_length
        return out


def compress(data: bytes, format: int = FORMAT_XZ, check: int = -1, preset: int | None = None,
             filters: list[Any] | None = None) -> bytes:
    """Compress a block of data.

    Refer to LZMACompressor's docstring for a description of the
    optional arguments *format*, *check*, *preset* and *filters*.

    For incremental compression, use an LZMACompressor instead.
    """
    comp = LZMACompressor(format, check, preset, filters)
    return comp.compress(data) + comp.flush()


def decompress(data: bytes, format: int = FORMAT_AUTO, memlimit: int | None = None,
               filters: list[Any] | None = None) -> bytes:
    """Decompress a block of data.

    Refer to LZMADecompressor's docstring for a description of the
    optional arguments *format*, *check* and *filters*.

    For incremental decompression, use an LZMADecompressor instead.
    """
    results: list[bytes] = []
    while True:
        decomp = LZMADecompressor(format, memlimit, filters)
        try:
            res = decomp.decompress(data)
        except LZMAError:
            if results:
                break  # Leftover data is not a valid LZMA/XZ stream; ignore it.
            raise  # Error on the first iteration; bail out.
        results.append(res)
        if not decomp.eof:
            raise LZMAError("Compressed data ended before the end-of-stream marker was reached")
        data = decomp.unused_data
        if not data:
            break
    return b"".join(results)


def is_check_supported(check_id: int, /) -> bool:
    """Test whether the given integrity check is supported.

    Always returns True for CHECK_NONE and CHECK_CRC32.
    """
    return _is_check_supported(_c_int(check_id))
