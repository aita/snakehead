# SPDX-License-Identifier: MIT AND PSF-2.0
"""Functions that read and write gzipped files.

Snakehead: compress() and decompress() alone, of bytes (bytes(b) of a bytearray b), over the C library
zlib (zlib.py). Not there: GzipFile and open() (not written yet); the command line.

This is CPython 3.14's Lib/gzip.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the functions of files left out; the header read from the bytes by position; integer arithmetic for struct's functions.
"""

import struct
import time
import zlib
from typing import Final

__all__ = ["BadGzipFile", "compress", "decompress"]

FTEXT: Final = 1
FHCRC: Final = 2
FEXTRA: Final = 4
FNAME: Final = 8
FCOMMENT: Final = 16

_COMPRESS_LEVEL_FAST: Final = 1
_COMPRESS_LEVEL_TRADEOFF: Final = 6
_COMPRESS_LEVEL_BEST: Final = 9


class BadGzipFile(OSError):
    """Exception raised in some cases for invalid gzip files."""


def _past(data: bytes, start: int, n: int) -> int:
    """The position past the n bytes at start, which must be there."""
    if len(data) - start < n:
        raise EOFError("Compressed file ended before the end-of-stream marker was reached")
    return start + n


def _number(data: bytes, at: int) -> int:
    """The four bytes at a position as an int, the lowest first."""
    return data[at] | data[at + 1] << 8 | data[at + 2] << 16 | data[at + 3] << 24


def _past_text(data: bytes, start: int) -> int:
    """The position past the null-terminated string at start."""
    end = data.find(b"\0", start)
    return len(data) if end < 0 else end + 1


def _header_end(data: bytes) -> int:
    """The length of the gzip header that data begins with."""
    if data[:2] != b"\037\213":
        raise BadGzipFile(f"Not a gzipped file ({data[:2]!r})")
    at = _past(data, 2, 8)
    if data[2] != 8:
        raise BadGzipFile("Unknown compression method")
    flag = data[3]
    if flag & FEXTRA:
        # Discard the extra field, if present
        start = at
        at = _past(data, start, 2)
        at = _past(data, at, data[start] | data[start + 1] << 8)
    if flag & FNAME:
        # Discard a null-terminated string containing the filename
        at = _past_text(data, at)
    if flag & FCOMMENT:
        # Discard a null-terminated string containing a comment
        at = _past_text(data, at)
    if flag & FHCRC:
        at = _past(data, at, 2)   # Discard the 16-bit header CRC
    return at


def compress(data: bytes, compresslevel: int = _COMPRESS_LEVEL_BEST, *, mtime: float | None = 0.0) -> bytes:
    """Compress data in one shot and return the compressed string.

    compresslevel sets the compression level in range of 0-9.
    mtime can be used to set the modification time.
    The modification time is set to 0 by default, for reproducibility.
    """
    # Wbits=31 automatically includes a gzip header and trailer.
    gzip_data = zlib.compress(data, level=compresslevel, wbits=31)
    seconds = int(time.time()) if mtime is None else int(mtime)
    # Reuse gzip header created by zlib, replace mtime and OS byte for
    # consistency.
    if not 0 <= seconds <= 0xFFFFFFFF:
        raise struct.error("'L' format requires 0 <= number <= 4294967295")
    return b"".join([gzip_data[:4], seconds.to_bytes(4, "little"), gzip_data[8:9], b"\xff", gzip_data[10:]])


def decompress(data: bytes) -> bytes:
    """Decompress a gzip compressed string in one shot.
    Return the decompressed string.
    """
    decompressed_members: list[bytes] = []
    while data:
        # Use a zlib raw deflate compressor
        start = _header_end(data)
        do = zlib.decompressobj(wbits=-zlib.MAX_WBITS)
        # Read all the data except the header
        decompressed = do.decompress(data[start:])
        if not do.eof or len(do.unused_data) < 8:
            raise EOFError("Compressed file ended before the end-of-stream marker was reached")
        crc = _number(do.unused_data, 0)
        length = _number(do.unused_data, 4)
        if crc != zlib.crc32(decompressed):
            raise BadGzipFile("CRC check failed")
        if length != (len(decompressed) & 0xFFFFFFFF):
            raise BadGzipFile("Incorrect length of data produced")
        decompressed_members.append(decompressed)
        data = do.unused_data[8:].lstrip(b"\0")
    return b"".join(decompressed_members)
