# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""Interface to the libbzip2 compression library.

Snakehead: compress(), decompress(), BZ2Compressor and BZ2Decompressor, of bytes (bytes(b) of a bytearray b),
over the C library libbzip2 itself, which snakehead build links into a program that imports this module
(docs/design/native-libs.md; runtime/native/bz2.cpp calls it). bz2 is this module, with its files (bz2.py) or without (nofiles/bz2.py).

This is CPython 3.14's Lib/bz2.py, and its Modules/_bz2module.c in Python over functions of the runtime's.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the files in bz2.py; the classes in Python.
"""

from typing import Any

from snakehead import cpp

__all__ = ["BZ2Compressor", "BZ2Decompressor", "compress", "decompress"]


# The runtime's (runtime/include/snakehead/native.hpp). An Any is a stream, or the reply of a call:
# what it made and how it went.


@cpp("snakehead::bz2::failure", allocates=None)
def _failure(reply: Any) -> int: ...


@cpp("snakehead::bz2::message", allocates=None)
def _message(reply: Any) -> str: ...


@cpp("snakehead::bz2::data", allocates=None)
def _data(reply: Any) -> bytes: ...


@cpp("snakehead::bz2::ended", allocates=None)
def _ended(reply: Any) -> bool: ...


@cpp("snakehead::bz2::left", allocates=None)
def _left(reply: Any) -> int: ...


@cpp("snakehead::bz2::made", allocates=None)
def _made(reply: Any) -> Any: ...


@cpp("snakehead::bz2::open_compress", raises=False, allocates="allocates a stream")
def _open_compress(level: int) -> Any: ...


@cpp("snakehead::bz2::open_decompress", raises=False, allocates="allocates a stream")
def _open_decompress() -> Any: ...


@cpp("snakehead::bz2::compress", waits=True, allocates="allocates bytes")
def _compress(stream: Any, data: bytes, finish: bool) -> Any: ...


@cpp("snakehead::bz2::decompress", waits=True, allocates="allocates bytes")
def _decompress(stream: Any, data: bytes, max_length: int) -> Any: ...


def _check(reply: Any) -> None:
    """raises what a call's reply says went wrong"""
    failure = _failure(reply)
    if failure == 1:
        raise OSError(_message(reply))
    if failure == 2:
        raise ValueError(_message(reply))
    if failure == 3:
        raise MemoryError()


class BZ2Compressor:
    """Create a compressor object for compressing data incrementally.

      compresslevel
        Compression level, as a number between 1 and 9.

    For one-shot compression, use the compress() function instead.
    """

    def __init__(self, compresslevel: int = 9, /) -> None:
        if not 1 <= compresslevel <= 9:
            raise ValueError("compresslevel must be between 1 and 9")
        reply = _open_compress(compresslevel)
        _check(reply)
        self._stream: Any = _made(reply)

    def compress(self, data: bytes, /) -> bytes:
        """Provide data to the compressor object.

        Returns a chunk of compressed data if possible, or b'' otherwise.

        When you have finished providing data to the compressor, call the
        flush() method to finish the compression process.
        """
        reply = _compress(self._stream, data, False)
        _check(reply)
        return _data(reply)

    def flush(self) -> bytes:
        """Finish the compression process.

        Returns the compressed data left in internal buffers.

        The compressor object may not be used after this method is called.
        """
        reply = _compress(self._stream, b"", True)
        _check(reply)
        return _data(reply)


class BZ2Decompressor:
    """Create a decompressor object for decompressing data incrementally.

    For one-shot decompression, use the decompress() function instead.
    """

    def __init__(self) -> None:
        reply = _open_decompress()
        _check(reply)
        self._stream: Any = _made(reply)
        self._input: bytes = b""
        self.eof: bool = False
        self.needs_input: bool = True
        self.unused_data: bytes = b""

    def decompress(self, data: bytes, max_length: int = -1) -> bytes:
        """Decompress *data*, returning uncompressed data as bytes.

        If *max_length* is nonnegative, returns at most *max_length* bytes
        of decompressed data.  If this limit is reached and further output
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
            raise EOFError("End of stream already reached")
        given = self._input + data if self._input else data
        self._input = b""
        if max_length == 0:
            self._input = given
            self.needs_input = not given
            return b""
        reply = _decompress(self._stream, given, max_length)
        if _failure(reply) != 0:
            self.needs_input = False
            _check(reply)
        left = _left(reply)
        rest = given[len(given) - left:] if left else b""
        if _ended(reply):
            self.eof = True
            self.needs_input = False
            self.unused_data = rest
        else:
            self._input = rest
            self.needs_input = not rest
        return _data(reply)


def compress(data: bytes, compresslevel: int = 9) -> bytes:
    """Compress a block of data.

    compresslevel, if given, must be a number between 1 and 9.

    For incremental compression, use a BZ2Compressor object instead.
    """
    comp = BZ2Compressor(compresslevel)
    return comp.compress(data) + comp.flush()


def decompress(data: bytes) -> bytes:
    """Decompress a block of data.

    For incremental decompression, use a BZ2Decompressor object instead.
    """
    results: list[bytes] = []
    while data:
        decomp = BZ2Decompressor()
        try:
            res = decomp.decompress(data)
        except OSError:
            if results:
                break  # Leftover data is not a valid bzip2 stream; ignore it.
            raise  # Error on the first iteration; bail out.
        results.append(res)
        if not decomp.eof:
            raise ValueError("Compressed data ended before the end-of-stream marker was reached")
        data = decomp.unused_data
    return b"".join(results)
