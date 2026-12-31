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

Snakehead: in typed code the format of pack(), unpack(), unpack_from(), pack_into(), iter_unpack()
and Struct is a constant, which the compiler reads and writes out as typed reads and writes (the
functions of this module whose names start with _ are what it writes); dynamic code takes any
format, and calls the functions below. After an error of pack_into() the bytes of the buffer that
it was to write are unspecified (CPython leaves other ones).

The layout, the checks and the messages are CPython 3.14's Modules/_struct.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written in the Snakehead subset.
"""

from __future__ import annotations

import sys
from collections.abc import Iterator
from typing import Any, Final

from snakehead.pragma import cpp

__all__ = ["Struct", "calcsize", "error", "pack", "pack_into", "unpack", "unpack_from", "iter_unpack",
           "_exact", "_start", "_snapshot", "_into_start", "_multiple", "_count",
           "_int", "_char", "_read_uint", "_read_int", "_read_bool", "_read_float",
           "_read_bytes", "_read_pascal", "_write_int", "_write_float", "_write_bytes",
           "_write_pascal"]


class error(Exception):
    pass


# -- the reads and writes of one item (the runtime's; offsets checked before) ----------------

@cpp("snakehead::structs::snapshot", raises=False, allocates="allocates a bytearray")
def _snapshot(buffer: bytearray, /) -> bytearray: ...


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


@cpp("snakehead::structs::number", allocates="runs an object's __index__, __float__ or __bool__")
def _number(value: Any, kind: int, /) -> Any: ...


# what _number() makes of an object of dynamic code
_AS_INT = 0  # its __index__()
_AS_FLOAT = 1  # its __float__(), or its __index__()
_AS_BOOL = 2  # bool() of it, and of any value
_TYPE_NAME = 3  # the name of any value's type


# -- the checks ------------------------------------------------------------------------------

def _int(value: int, code: str, size: int, signed: bool) -> int:
    """value, if it fits the format's size bytes"""
    # (by what the bits above say: the limits of 8 bytes are no ints where an int has 64 bits)
    bits = 8 * size
    above = value >> (bits - 1)
    if above == 0:
        return value
    if code == "P":
        # (a pointer takes a signed or an unsigned value)
        if above < -1 or value >> bits > 0:
            raise error("int too large to convert")
        return value if value >= 0 else value + (1 << bits)
    if not -1 <= above <= 0 if signed else above < 0 or value >> bits != 0:
        raise error(f"'{code}' format requires {_limits(size, signed)}")
    return value


def _limits(size: int, signed: bool) -> str:
    k = 0 if size == 1 else 1 if size == 2 else 2 if size == 4 else 3
    if signed:
        half = ("128", "32768", "2147483648", "9223372036854775808")[k]
        most = ("127", "32767", "2147483647", "9223372036854775807")[k]
        return f"-{half} <= number <= {most}"
    return f"0 <= number <= {('255', '65535', '4294967295', '18446744073709551615')[k]}"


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


def _name(value: Any) -> str:
    name = _number(value, _TYPE_NAME)
    return name if isinstance(name, str) else "object"


def _index(offset: Any) -> int:
    value = _number(offset, _AS_INT)
    if isinstance(value, bool):
        return 1 if value else 0
    if isinstance(value, int):
        return value
    raise TypeError(f"'{_name(offset)}' object cannot be interpreted as an integer")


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


# what _groups() gave for the formats read last, as CPython keeps their compiled forms
_known: dict[str, tuple[list[tuple[str, int, int, int]], int]] = {}


def _groups(format: str) -> tuple[list[tuple[str, int, int, int]], int]:
    """The groups of a format, (code, count, offset, size of one item), and its size; the list is not to be changed"""
    known = _known.get(format)
    if known is None:
        known = _read_groups(format)
        if len(_known) >= 100:
            _known.clear()
        _known[format] = known
    return known


def _read_groups(format: str) -> tuple[list[tuple[str, int, int, int]], int]:
    groups: list[tuple[str, int, int, int]] = []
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
        groups.append((c, count, size, item))
        size += count * item
    return groups, size


def _text(format: str | bytes) -> str:
    """A format as a str, which its errors before its first character are of"""
    if isinstance(format, bytes):
        text = format.decode("latin-1")
    elif format in _known:
        return format
    else:
        format.encode("ascii")
        text = format
    if "\0" in text:
        raise error("embedded null character")
    return text


def calcsize(format: str | bytes, /) -> int:
    """Return size in bytes of the struct described by the format string."""
    return _groups(_text(format))[1]


# -- a format read when the program runs (dynamic code's calls; typed code's, whose formats are
#    constants, are written out by the compiler: compiler/ocaml/src/semantic/struct_expand.ml) -------

def _items(format: str, buffer: bytes, start: int) -> list[Any]:
    little = not format.startswith((">", "!"))
    out: list[Any] = []
    for code, count, offset, size in _groups(format)[0]:
        at = start + offset
        if code == "s":
            out.append(_read_bytes(buffer, at, count))
        elif code == "p":
            out.append(_read_pascal(buffer, at, count))
        elif code != "x":
            for k in range(count):
                if code == "c":
                    out.append(_read_bytes(buffer, at + k, 1))
                elif code == "?":
                    out.append(_read_bool(buffer, at + k))
                elif code in "efd":
                    out.append(_read_float(buffer, at + k * size, size, little))
                elif code in "bhilqn":
                    out.append(_read_int(buffer, at + k * size, size, little))
                else:
                    out.append(_read_uint(buffer, at + k * size, size, little))
    return out


def _as_int(value: Any) -> int:
    if isinstance(value, bool):
        return 1 if value else 0
    if isinstance(value, int):
        return value
    made = _number(value, _AS_INT)
    if isinstance(made, int):
        return made
    raise error("required argument is not an integer")


def _as_float(value: Any) -> float:
    if isinstance(value, float):
        return value
    if isinstance(value, bool):
        return 1.0 if value else 0.0
    # (whatever the conversion raises is this error, as in CPython)
    try:
        made = _number(value, _AS_FLOAT)
        if isinstance(made, float):
            return made
        if isinstance(made, int):
            return float(made)
    except Exception:
        pass
    raise error("required argument is not a float")


def _as_bytes(value: Any, code: str) -> bytes:
    if isinstance(value, bytes):
        return value
    if isinstance(value, bytearray) and code != "c":
        return bytes(value)
    if code == "c":
        raise error("char format requires a bytes object of length 1")
    raise error(f"argument for '{code}' must be a bytes object")


def _truth(value: Any) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, int):
        return value != 0
    if isinstance(value, float):
        return value != 0.0
    if isinstance(value, str):
        return len(value) > 0
    if isinstance(value, bytes):
        return len(value) > 0
    if isinstance(value, bytearray):
        return len(value) > 0
    if isinstance(value, list):
        return len(value) > 0
    if isinstance(value, dict):
        return len(value) > 0
    if value is None:
        return False
    made = _number(value, _AS_BOOL)
    if isinstance(made, bool):
        return made
    raise error("a '?' takes a bool, a number, a str, bytes, a list, a dict or None here")


def _unchanged(out: bytearray, length: int) -> None:
    """The program's __index__ may have resized the buffer whose offsets were checked"""
    if len(out) != length:
        raise BufferError("Existing exports of data: object cannot be re-sized")


def _fill(format: str, out: bytearray, start: int, values: tuple[Any, ...]) -> None:
    little = not format.startswith((">", "!"))
    length = len(out)
    i = 0
    for code, count, offset, size in _groups(format)[0]:
        at = start + offset
        if code == "s":
            _write_bytes(out, at, count, _as_bytes(values[i], code))
            i += 1
        elif code == "p":
            _write_pascal(out, at, count, _as_bytes(values[i], code))
            i += 1
        elif code != "x":
            for k in range(count):
                value = values[i]
                i += 1
                if code == "c":
                    _write_bytes(out, at + k, 1, _char(_as_bytes(value, code)))
                elif code == "?":
                    bit = 1 if _truth(value) else 0
                    _unchanged(out, length)
                    _write_int(out, at + k, 1, little, bit)
                elif code in "efd":
                    real = _as_float(value)
                    _unchanged(out, length)
                    _write_float(out, at + k * size, size, little, real)
                else:
                    whole = _int(_as_int(value), code, size, code in "bhilqn")
                    _unchanged(out, length)
                    _write_int(out, at + k * size, size, little, whole)


def _expected(format: str) -> int:
    """How many values pack() takes"""
    n = 0
    for code, count, _offset, _size in _groups(format)[0]:
        if code in "sp":
            n += 1
        elif code != "x":
            n += count
    return n


def _held(buffer: bytes | bytearray) -> bytes:
    return buffer if isinstance(buffer, bytes) else bytes(_snapshot(buffer))


def unpack(format: str | bytes, buffer: bytes | bytearray, /) -> tuple[Any, ...]:
    """Return a tuple containing values unpacked according to the format string."""
    text = _text(format)
    size = _groups(text)[1]
    b = _held(buffer)
    return tuple(_items(text, b, _exact(len(b), size)))


def unpack_from(format: str | bytes, buffer: bytes | bytearray, offset: Any = 0) -> tuple[Any, ...]:
    """Return a tuple containing values unpacked according to the format string."""
    text = _text(format)
    size = _groups(text)[1]
    at = _index(offset)
    if not -sys.maxsize - 1 <= at <= sys.maxsize:
        raise OverflowError("Python int too large to convert to C ssize_t")
    b = _held(buffer)
    return tuple(_items(text, b, _start(len(b), at, size)))


def _records(format: str, buffer: bytes, records: int, size: int) -> Iterator[tuple[Any, ...]]:
    for k in range(records):
        yield tuple(_items(format, buffer, k * size))


def iter_unpack(format: str | bytes, buffer: bytes | bytearray, /) -> Iterator[tuple[Any, ...]]:
    """Return an iterator yielding tuples unpacked from the given bytes."""
    text = _text(format)
    size = _groups(text)[1]
    b = _held(buffer)
    return _records(text, b, _multiple(len(b), size), size)


def pack(format: str | bytes, /, *values: Any) -> bytes:
    """Return a bytes object containing the values packed according to the format string."""
    text = _text(format)
    out = bytearray(_groups(text)[1])
    _count("pack", _expected(text), len(values))
    _fill(text, out, 0, values)
    return bytes(out)


def pack_into(format: str | bytes, buffer: bytearray, offset: Any, /, *values: Any) -> None:
    """Pack the values and write the packed bytes into the buffer starting at offset."""
    text = _text(format)
    size = _groups(text)[1]
    _count("pack_into", _expected(text), len(values))
    index = _index(offset)
    if not -sys.maxsize - 1 <= index <= sys.maxsize:
        raise IndexError(f"cannot fit '{_name(offset)}' into an index-sized integer")
    at = _into_start(len(buffer), index, size)
    _write_bytes(buffer, at, size, b"")
    _fill(text, buffer, at, values)


class Struct:
    """Struct(format) --> compiled struct object"""

    size: int = -1  # (what an object of a subclass has before its __init__ calls this one)

    def __init__(self, format: str | bytes) -> None:
        # (a format that is an error leaves the object, made before, as it was)
        text = _text(format)
        size = _groups(text)[1]
        self.format = text
        self.size = size

    def __repr__(self) -> str:
        return f"{type(self).__name__}({self.format!r})"

    def unpack(self, buffer: bytes | bytearray, /) -> tuple[Any, ...]:
        """Return a tuple containing unpacked values."""
        return unpack(self.format, buffer)

    def unpack_from(self, buffer: bytes | bytearray, offset: Any = 0) -> tuple[Any, ...]:
        """Return a tuple containing unpacked values."""
        return unpack_from(self.format, buffer, offset)

    def iter_unpack(self, buffer: bytes | bytearray, /) -> Iterator[tuple[Any, ...]]:
        """Return an iterator yielding tuples."""
        return iter_unpack(self.format, buffer)

    def pack(self, *values: Any) -> bytes:
        """Return a bytes object containing values packed according to the format string."""
        return pack(self.format, *values)

    def pack_into(self, buffer: bytearray, offset: Any, /, *values: Any) -> None:
        """Pack the values and write the packed bytes into the buffer starting at offset."""
        pack_into(self.format, buffer, offset, *values)
