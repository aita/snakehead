# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""The functions in this module allow compression and decompression using the
zlib library, which is based on GNU zip.

adler32(string[, start]) -- Compute an Adler-32 checksum.
compress(data[, level]) -- Compress data, with compression level 0-9 or -1.
compressobj([level[, ...]]) -- Return a compressor object.
crc32(string[, start]) -- Compute a CRC-32 checksum.
decompress(string,[wbits],[bufsize]) -- Decompresses a compressed string.
decompressobj([wbits[, zdict]]) -- Return a decompressor object.

'wbits' is window buffer size and container format.
Compressor objects support compress() and flush() methods; decompressor
objects support decompress() and flush().

Snakehead: the C library zlib itself, which snakehead build links into a program that imports this
module (docs/design/native-libs.md; runtime/native/zlib.cpp calls it). Data is bytes (bytes(b) of a
bytearray b). The objects' classes are _Compress and _Decompress, typeshed's names, which an
annotation may use. An empty zdict is none.

The behaviour, the messages and the docstrings are CPython 3.14's Modules/zlibmodule.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: the classes and the checks of arguments in Python, over functions of the runtime's.
"""

from typing import Any, Final

from snakehead import cpp

__all__ = ["DEFLATED", "DEF_BUF_SIZE", "DEF_MEM_LEVEL", "MAX_WBITS", "ZLIB_RUNTIME_VERSION", "ZLIB_VERSION",
           "Z_BEST_COMPRESSION", "Z_BEST_SPEED", "Z_BLOCK", "Z_DEFAULT_COMPRESSION", "Z_DEFAULT_STRATEGY",
           "Z_FILTERED", "Z_FINISH", "Z_FIXED", "Z_FULL_FLUSH", "Z_HUFFMAN_ONLY", "Z_NO_COMPRESSION",
           "Z_NO_FLUSH", "Z_PARTIAL_FLUSH", "Z_RLE", "Z_SYNC_FLUSH", "Z_TREES", "_Compress", "_Decompress",
           "_ZlibDecompressor", "adler32", "compress", "compressobj", "crc32", "decompress", "decompressobj", "error"]


# The runtime's (runtime/include/snakehead/native.hpp). An Any is a stream, or the reply of a call:
# what it made and how it went.


@cpp("snakehead::zlib::failure", raises=False, allocates=None)
def _failure(reply: Any) -> int: ...


@cpp("snakehead::zlib::message", raises=False, allocates=None)
def _message(reply: Any) -> str: ...


@cpp("snakehead::zlib::data", raises=False, allocates=None)
def _data(reply: Any) -> bytes: ...


@cpp("snakehead::zlib::ended", raises=False, allocates=None)
def _ended(reply: Any) -> bool: ...


@cpp("snakehead::zlib::left", raises=False, allocates=None)
def _left(reply: Any) -> int: ...


@cpp("snakehead::zlib::made", raises=False, allocates=None)
def _made(reply: Any) -> Any: ...


@cpp("snakehead::zlib::compress", raises=False, waits=True, allocates="allocates bytes")
def _compress(data: bytes, level: int, wbits: int) -> Any: ...


@cpp("snakehead::zlib::decompress", raises=False, waits=True, allocates="allocates bytes")
def _decompress(data: bytes, wbits: int, bufsize: int) -> Any: ...


@cpp("snakehead::zlib::open_deflate", raises=False, allocates="allocates a stream")
def _open_deflate(level: int, method: int, wbits: int, mem_level: int, strategy: int, zdict: bytes) -> Any: ...


@cpp("snakehead::zlib::open_inflate", raises=False, allocates="allocates a stream")
def _open_inflate(wbits: int, zdict: bytes) -> Any: ...


@cpp("snakehead::zlib::deflate", raises=False, waits=True, allocates="allocates bytes")
def _deflate(stream: Any, data: bytes, flush: int) -> Any: ...


@cpp("snakehead::zlib::inflate", raises=False, waits=True, allocates="allocates bytes")
def _inflate(stream: Any, data: bytes, zdict: bytes, max_length: int, finish: bool) -> Any: ...


@cpp("snakehead::zlib::copy", raises=False, waits=True, allocates="allocates a stream")
def _copy(stream: Any) -> Any: ...


@cpp("snakehead::zlib::crc32", raises=False, waits=True, allocates=None)
def _crc32(data: bytes, value: int) -> int: ...


@cpp("snakehead::zlib::adler32", raises=False, waits=True, allocates=None)
def _adler32(data: bytes, value: int) -> int: ...


@cpp("snakehead::zlib::version", raises=False, allocates="allocates a str")
def _version(runtime: bool) -> str: ...


MAX_WBITS: Final = 15
DEFLATED: Final = 8
DEF_MEM_LEVEL: Final = 8
DEF_BUF_SIZE: Final = 16384
Z_NO_COMPRESSION: Final = 0
Z_BEST_SPEED: Final = 1
Z_BEST_COMPRESSION: Final = 9
Z_DEFAULT_COMPRESSION: Final = -1
Z_FILTERED: Final = 1
Z_HUFFMAN_ONLY: Final = 2
Z_RLE: Final = 3
Z_FIXED: Final = 4
Z_DEFAULT_STRATEGY: Final = 0
Z_NO_FLUSH: Final = 0
Z_PARTIAL_FLUSH: Final = 1
Z_SYNC_FLUSH: Final = 2
Z_FULL_FLUSH: Final = 3
Z_FINISH: Final = 4
Z_BLOCK: Final = 5
Z_TREES: Final = 6
ZLIB_VERSION: str = _version(False)
ZLIB_RUNTIME_VERSION: str = _version(True)


class error(Exception):
    pass


# (the defaults below are written as numbers, not as the constants' names: a function called as a
# value by dynamic code has constants for defaults alone)


def _check(reply: Any) -> None:
    """raises what a call's reply says went wrong"""
    failure = _failure(reply)
    if failure == 1:
        raise error(_message(reply))
    if failure == 2:
        raise ValueError(_message(reply))
    if failure == 3:
        raise MemoryError(_message(reply))


def _c_int(value: int) -> int:
    if value > 2147483647 or value < -2147483648:
        raise OverflowError("Python int too large to convert to C int")
    return value


def _c_ssize_t(value: int) -> int:
    if value > 9223372036854775807 or value < -9223372036854775808:
        raise OverflowError("Python int too large to convert to C ssize_t")
    return value


def _check_zdict(zdict: bytes) -> None:
    if len(zdict) > 4294967295:
        raise OverflowError("zdict length does not fit in an unsigned int")


class _Compress:
    def __init__(self, stream: Any) -> None:
        self._stream: Any = stream

    def compress(self, data: bytes, /) -> bytes:
        """Returns a bytes object containing compressed data.

          data
            Binary data to be compressed.

        After calling this function, some of the input data may still
        be stored in internal buffers for later processing.
        Call the flush() method to clear these buffers.
        """
        reply = _deflate(self._stream, data, Z_NO_FLUSH)
        _check(reply)
        return _data(reply)

    def flush(self, mode: int = 4, /) -> bytes:
        """Return a bytes object containing any remaining compressed data.

          mode
            One of the constants Z_SYNC_FLUSH, Z_FULL_FLUSH, Z_FINISH.
            If mode == Z_FINISH, the compressor object can no longer be
            used after calling the flush() method.  Otherwise, more data
            can still be compressed.
        """
        # Flushing with Z_NO_FLUSH is a no-op, so there's no point in
        # doing any work at all; just return an empty string.
        if _c_int(mode) == Z_NO_FLUSH:
            return b""
        reply = _deflate(self._stream, b"", mode)
        _check(reply)
        return _data(reply)

    def copy(self) -> _Compress:
        """Return a copy of the compression object."""
        reply = _copy(self._stream)
        _check(reply)
        return _Compress(_made(reply))

    def __copy__(self) -> _Compress:
        return self.copy()

    def __deepcopy__(self, memo: Any, /) -> _Compress:
        return self.copy()


class _Decompress:
    def __init__(self, stream: Any, zdict: bytes) -> None:
        self._stream: Any = stream
        self._zdict: bytes = zdict
        self.unused_data: bytes = b""
        self.unconsumed_tail: bytes = b""
        self.eof: bool = False

    def _save(self, data: bytes, reply: Any) -> None:
        """keeps the input a call did not use, in unused_data or unconsumed_tail"""
        left = _left(reply)
        rest = data[len(data) - left:]
        if _ended(reply):
            # The end of the compressed data has been reached. Store the leftover
            # input data in self.unused_data.
            if left:
                self.unused_data += rest
            left = 0
        if left or self.unconsumed_tail:
            # This code handles two distinct cases:
            # 1. Output limit was reached. Save leftover input in unconsumed_tail.
            # 2. All input data was consumed. Clear unconsumed_tail.
            self.unconsumed_tail = rest

    def decompress(self, data: bytes, /, max_length: int = 0) -> bytes:
        """Return a bytes object containing the decompressed version of the data.

          data
            The binary data to decompress.
          max_length
            The maximum allowable length of the decompressed data.
            Unconsumed input data will be stored in
            the unconsumed_tail attribute.

        After calling this function, some of the input data may still be
        stored in internal buffers for later processing.
        Call the flush() method to clear these buffers.
        """
        if _c_ssize_t(max_length) < 0:
            raise ValueError("max_length must be non-negative")
        reply = _inflate(self._stream, data, self._zdict, max_length, False)
        self._save(data, reply)
        if _ended(reply):
            self.eof = True
        _check(reply)
        return _data(reply)

    def flush(self, length: int = 16384, /) -> bytes:
        """Return a bytes object containing any remaining decompressed data.

          length
            the initial size of the output buffer.
        """
        if _c_ssize_t(length) <= 0:
            raise ValueError("length must be greater than zero")
        data = self.unconsumed_tail
        reply = _inflate(self._stream, data, b"", 0, True)
        self._save(data, reply)
        if _ended(reply):
            self.eof = True
        _check(reply)
        return _data(reply)

    def copy(self) -> _Decompress:
        """Return a copy of the decompression object."""
        reply = _copy(self._stream)
        _check(reply)
        other = _Decompress(_made(reply), self._zdict)
        other.unused_data = self.unused_data
        other.unconsumed_tail = self.unconsumed_tail
        other.eof = self.eof
        return other

    def __copy__(self) -> _Decompress:
        return self.copy()

    def __deepcopy__(self, memo: Any, /) -> _Decompress:
        return self.copy()


class _ZlibDecompressor:
    """Create a decompressor object for decompressing data incrementally.

      wbits = 15
      zdict
         The predefined compression dictionary. This is a sequence of bytes
         (such as a bytes object) containing subsequences that are expected
         to occur frequently in the data that is to be compressed. Those
         subsequences that are expected to be most common should come at the
         end of the dictionary. This must be the same dictionary as used by the
         compressor that produced the input data.
    """

    def __init__(self, wbits: int = 15, zdict: bytes = b"") -> None:
        self._stream: _Decompress = decompressobj(wbits, zdict)
        self._input: bytes = b""
        self.eof: bool = False
        self.needs_input: bool = True

    @property
    def unused_data(self) -> bytes:
        return self._stream.unused_data

    def decompress(self, data: bytes, max_length: int = -1) -> bytes:
        """Decompress *data*, returning uncompressed data as bytes.

        If *max_length* is nonnegative, returns at most *max_length* bytes of
        decompressed data. If this limit is reached and further output can be
        produced, *self.needs_input* will be set to ``False``. In this case, the next
        call to *decompress()* may provide *data* as b'' to obtain more of the output.

        If all of the input data was decompressed and returned (either because this
        was less than *max_length* bytes, or because *max_length* was negative),
        *self.needs_input* will be set to True.

        Attempting to decompress data after the end of stream is reached raises an
        EOFError.  Any data found after the end of the stream is ignored and saved in
        the unused_data attribute.
        """
        if self.eof:
            raise EOFError("End of stream already reached")
        limit = _c_ssize_t(max_length)
        given = self._input + data if self._input else data
        self._input = b""
        out = b""
        if limit == 0:
            self._input = given
        else:
            out = self._stream.decompress(given, limit if limit > 0 else 0)
            self._input = self._stream.unconsumed_tail
        self.eof = self._stream.eof
        self.needs_input = not self.eof and not self._input
        return out


def compress(data: bytes, /, level: int = -1, wbits: int = 15) -> bytes:
    """Returns a bytes object containing compressed data.

      data
        Binary data to be compressed.
      level
        Compression level, in 0-9 or -1.
      wbits
        The window buffer size and container format.
    """
    reply = _compress(data, _c_int(level), _c_int(wbits))
    _check(reply)
    return _data(reply)


def decompress(data: bytes, /, wbits: int = 15, bufsize: int = 16384) -> bytes:
    """Returns a bytes object containing the uncompressed data.

      data
        Compressed data.
      wbits
        The window buffer size and container format.
      bufsize
        The initial output buffer size.
    """
    _c_int(wbits)
    if _c_ssize_t(bufsize) < 0:
        raise ValueError("bufsize must be non-negative")
    reply = _decompress(data, wbits, bufsize)
    _check(reply)
    return _data(reply)


def compressobj(level: int = -1, method: int = 8, wbits: int = 15,
                memLevel: int = 8, strategy: int = 0, zdict: bytes = b"") -> _Compress:
    """Return a compressor object.

      level
        The compression level (an integer in the range 0-9 or -1; default is
        currently equivalent to 6).  Higher compression levels are slower,
        but produce smaller results.
      method
        The compression algorithm.  If given, this must be DEFLATED.
      wbits
        +9 to +15: The base-two logarithm of the window size.  Include a zlib
            container.
        -9 to -15: Generate a raw stream.
        +25 to +31: Include a gzip container.
      memLevel
        Controls the amount of memory used for internal compression state.
        Valid values range from 1 to 9.  Higher values result in higher memory
        usage, faster compression, and smaller output.
      strategy
        Used to tune the compression algorithm.  Possible values are
        Z_DEFAULT_STRATEGY, Z_FILTERED, and Z_HUFFMAN_ONLY.
      zdict
        The predefined compression dictionary - a sequence of bytes
        containing subsequences that are likely to occur in the input data.
    """
    _check_zdict(zdict)
    reply = _open_deflate(_c_int(level), _c_int(method), _c_int(wbits), _c_int(memLevel), _c_int(strategy), zdict)
    _check(reply)
    return _Compress(_made(reply))


def decompressobj(wbits: int = 15, zdict: bytes = b"") -> _Decompress:
    """Return a decompressor object.

      wbits
        The window buffer size and container format.
      zdict
        The predefined compression dictionary.  This must be the same
        dictionary as used by the compressor that produced the input data.
    """
    _check_zdict(zdict)
    reply = _open_inflate(_c_int(wbits), zdict)
    _check(reply)
    return _Decompress(_made(reply), zdict)


def crc32(data: bytes, value: int = 0, /) -> int:
    """Compute a CRC-32 checksum of data.

      value
        Starting value of the checksum.

    The returned checksum is an integer.
    """
    return _crc32(data, value & 0xFFFFFFFF)


def adler32(data: bytes, value: int = 1, /) -> int:
    """Compute an Adler-32 checksum of data.

      value
        Starting value of the checksum.

    The returned checksum is an integer.
    """
    return _adler32(data, value & 0xFFFFFFFF)
