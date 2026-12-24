# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""Functions to convert between Python values and C structs.

Python bytes objects are used to hold the data representing the C struct
and also as format strings to describe the layout of data in the C struct.

The optional first format char indicates byte order, size and alignment:
    @: native order, size & alignment (default)
    =: native order, std. size & alignment
    <: little-endian, std. size & alignment
    >: big-endian, std. size & alignment
    !: same as >

The remaining chars indicate types of args and must match exactly;
these can be preceded by a decimal repeat count:
    x: pad byte (no data); c:char; b:signed byte; B:unsigned byte;
    ?: _Bool; h:short; H:unsigned short; i:int; I:unsigned int;
    l:long; L:unsigned long; f:float; d:double; e:half-float.
Special cases (preceding decimal count indicates length):
    s:string (array of char); p: pascal string (with count byte).
Special cases (only available in native format):
    n:ssize_t; N:size_t; P:void* (an int).

Snakehead: pack(), unpack(), unpack_from(), pack_into(), iter_unpack() and Struct take a
constant format, which the compiler reads and writes out as typed reads and writes (the
functions of this module whose names start with _ are what it writes).

The layout, the checks and the messages are CPython 3.14's Modules/_struct.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written in the Snakehead subset.
"""

from __future__ import annotations

import sys
from typing import Final

from snakehead.pragma import cpp

__all__ = ["Struct", "calcsize", "error", "_exact", "_start", "_into_start", "_multiple", "_count",
           "_int", "_char", "_read_uint", "_read_int", "_read_bool", "_read_float",
           "_read_bytes", "_read_pascal", "_write_int", "_write_float", "_write_bytes",
           "_write_pascal"]


class error(Exception):
    pass


# -- the reads and writes of one item (the runtime's; offsets checked before) ----------------

@cpp("snakehead::structs::read_uint", raises=False, allocates=None)
def _read_uint(buffer: bytes, at: int, size: int, little: bool, /) -> int: ...


@cpp("snakehead::structs::read_int", raises=False, allocates=None)
def _read_int(buffer: bytes, at: int, size: int, little: bool, /) -> int: ...


@cpp("snakehead::structs::read_bool", raises=False, allocates=None)
def _read_bool(buffer: bytes, at: int, /) -> bool: ...


@cpp("snakehead::structs::read_float", raises=False, allocates=None)
def _read_float(buffer: bytes, at: int, size: int, little: bool, /) -> float: ...


@cpp("snakehead::structs::read_bytes", raises=False, allocates="allocates a bytes")
def _read_bytes(buffer: bytes, at: int, n: int, /) -> bytes: ...


@cpp("snakehead::structs::read_pascal", raises=False, allocates="allocates a bytes")
def _read_pascal(buffer: bytes, at: int, n: int, /) -> bytes: ...


@cpp("snakehead::structs::write_int", raises=False, allocates=None)
def _write_int(out: bytearray, at: int, size: int, little: bool, value: int, /) -> None: ...


@cpp("snakehead::structs::write_float", allocates=None)
def _write_float(out: bytearray, at: int, size: int, little: bool, value: float, /) -> None: ...


@cpp("snakehead::structs::write_bytes", raises=False, allocates=None)
def _write_bytes(out: bytearray, at: int, n: int, value: bytes, /) -> None: ...


@cpp("snakehead::structs::write_pascal", raises=False, allocates=None)
def _write_pascal(out: bytearray, at: int, n: int, value: bytes, /) -> None: ...


@cpp("snakehead::structs::native_long", raises=False, pure=True, allocates=None)
def _native_long() -> int: ...


@cpp("snakehead::structs::native_pointer", raises=False, pure=True, allocates=None)
def _native_pointer() -> int: ...


# -- the checks ------------------------------------------------------------------------------

def _int(value: int, code: str, size: int, signed: bool) -> int:
    """value, if it fits the format's size bytes"""
    bits = 8 * size
    low = -(1 << (bits - 1)) if signed else 0
    high = (1 << (bits - 1)) - 1 if signed else (1 << bits) - 1
    if code == "P":
        # (a pointer takes a signed or an unsigned value)
        if not -(1 << (bits - 1)) <= value < 1 << bits:
            raise error("int too large to convert")
        return value if value >= 0 else value + (1 << bits)
    if not low <= value <= high:
        raise error(f"'{code}' format requires {low} <= number <= {high}")
    return value


def _char(value: bytes) -> bytes:
    if len(value) != 1:
        raise error("char format requires a bytes object of length 1")
    return value


def _count(function: str, expected: int, got: int) -> None:
    if got != expected:
        raise error(f"{function} expected {expected} items for packing (got {got})")


def _exact(length: int, size: int) -> int:
    """unpack(): the buffer is the format's size; the offset it starts at"""
    if length != size:
        raise error(f"unpack requires a buffer of {size} bytes")
    return 0


def _start(length: int, offset: int, size: int) -> int:
    """unpack_from(): where the format starts in a buffer of length bytes"""
    if offset < 0:
        if offset + size > 0:
            raise error(f"not enough data to unpack {size} bytes at offset {offset}")
        if offset + length < 0:
            raise error(f"offset {offset} out of range for {length}-byte buffer")
        offset += length
    if length - offset < size:
        raise error(f"unpack_from requires a buffer of at least {size + offset} bytes for unpacking "
                    f"{size} bytes at offset {offset} (actual buffer size is {length})")
    return offset


def _into_start(length: int, offset: int, size: int) -> int:
    """pack_into(): where the format starts in a buffer of length bytes"""
    if offset < 0:
        if offset + size > 0:
            raise error(f"no space to pack {size} bytes at offset {offset}")
        if offset + length < 0:
            raise error(f"offset {offset} out of range for {length}-byte buffer")
        offset += length
    if length - offset < size:
        raise error(f"pack_into requires a buffer of at least {size + offset} bytes for packing "
                    f"{size} bytes at offset {offset} (actual buffer size is {length})")
    return offset


def _multiple(length: int, size: int) -> int:
    """iter_unpack(): how many items of the format the buffer holds"""
    if size == 0:
        raise error("cannot iteratively unpack with a struct of length 0")
    if length % size != 0:
        raise error(f"iterative unpacking requires a buffer of a multiple of {size} bytes")
    return length // size


# -- the layout of a format ------------------------------------------------------------------

_MAX: Final = sys.maxsize


def _item_size(code: str, native: bool) -> int:
    """the size of one item of code (0: no such code here)"""
    if code in "xcbB?sp":
        return 1
    if code in "hHe":
        return 2
    if code in "iIf":
        return 4
    if code in "qQd":
        return 8
    if code in "lL":
        return _native_long() if native else 4
    if native and code in "nNP":
        return _native_pointer()
    return 0


def calcsize(format: str, /) -> int:
    """Return size in bytes of the struct described by the format string."""
    native = True
    i = 0
    n = len(format)
    if n and format[0] in "@=<>!":
        native = format[0] == "@"
        i = 1
    size = 0
    while i < n:
        c = format[i]
        i += 1
        if c in " \t\n\r\f\v":
            continue
        count = 1
        if c in "0123456789":
            count = ord(c) - ord("0")
            while i < n and format[i] in "0123456789":
                digit = ord(format[i]) - ord("0")
                if count > (_MAX - digit) // 10:
                    raise error("total struct size too long")
                count = count * 10 + digit
                i += 1
            if i >= n:
                raise error("repeat count given without format specifier")
            c = format[i]
            i += 1
        item = _item_size(c, native)
        if item == 0:
            raise error("bad char in struct format")
        if native and item > 1:
            size = (size + item - 1) // item * item
        if count > (_MAX - size) // item:
            raise error("total struct size too long")
        size += count * item
    return size


class Struct:
    """Struct(format) --> compiled struct object"""

    def __init__(self, format: str) -> None:
        self.format = format
        self.size = calcsize(format)
