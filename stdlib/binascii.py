# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""Conversion between binary data and ASCII.

Snakehead: hexlify(), b2a_hex(), unhexlify(), a2b_hex(), b2a_base64(), a2b_base64() and crc32() of
bytes (not a str or a bytearray), sep= a str; Error and Incomplete. a2b_qp() and b2a_qp()
(quoted-printable). Not there: uu and the other CRCs.

The behaviour and the messages are CPython 3.14's Modules/binascii.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written in the Snakehead subset.
"""



from snakehead.pragma import cpp

__all__ = ["Error", "Incomplete", "a2b_base64", "a2b_hex", "a2b_qp", "b2a_base64", "b2a_hex", "b2a_qp", "crc32", "hexlify",
           "unhexlify"]


class Error(ValueError):
    pass


class Incomplete(Exception):
    pass


_HEX = b"0123456789abcdef"


# the loops over whole strings, which the runtime has (snakehead/bytes.hpp says what each gives)
@cpp("snakehead::binascii::hex_text", raises=False, allocates="allocates a bytes")
def _hex_text(data: bytes, /) -> bytes: ...


@cpp("snakehead::binascii::hex_data", raises=False, allocates="allocates a bytes")
def _hex_data(text: bytes, /) -> bytes: ...


@cpp("snakehead::binascii::qp_data", raises=False, allocates="allocates a bytes")
def _qp_data(data: bytes, header: bool, /) -> bytes: ...


@cpp("snakehead::binascii::qp_text", raises=False, allocates="allocates a bytes")
def _qp_text(data: bytes, quotetabs: bool, istext: bool, header: bool, /) -> bytes: ...


@cpp("snakehead::binascii::base64_text", raises=False, allocates="allocates a bytes")
def _base64_text(data: bytes, newline: bool, /) -> bytes: ...


@cpp("snakehead::binascii::base64_data", raises=False, allocates="allocates a bytes")
def _base64_data(text: bytes, /) -> bytes: ...


_BASE64 = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"


def _values(alphabet: bytes) -> list[int]:
    """the value of each byte in the alphabet, 64 where it has none"""
    table = [64] * 256
    for i in range(len(alphabet)):
        table[alphabet[i]] = i
    return table


_BASE64_VALUES = _values(_BASE64)


def b2a_hex(data: bytes, sep: str = "", bytes_per_sep: int = 1) -> bytes:
    """Hexadecimal representation of binary data."""
    out = bytearray()
    n = len(data)
    group = 0
    mark = 0
    if sep:
        if len(sep) != 1:
            raise ValueError("sep must be length 1.")
        mark = ord(sep)
        if mark > 127:
            raise ValueError("sep must be ASCII.")
        group = abs(bytes_per_sep)
    if not group:
        return _hex_text(data)
    for i in range(n):
        # a separator between groups counted from the right (positive) or the left
        if i and ((n - i) % group == 0 if bytes_per_sep > 0 else i % group == 0):
            out.append(mark)
        b = data[i]
        out.append(_HEX[b >> 4])
        out.append(_HEX[b & 15])
    return bytes(out)


def hexlify(data: bytes, sep: str = "", bytes_per_sep: int = 1) -> bytes:
    """Hexadecimal representation of binary data."""
    return b2a_hex(data, sep, bytes_per_sep)


def a2b_hex(hexstr: bytes, /) -> bytes:
    """Binary data of hexadecimal representation."""
    if len(hexstr) % 2:
        raise Error("Odd-length string")
    out = _hex_data(hexstr)
    if len(out) * 2 < len(hexstr):
        raise Error("Non-hexadecimal digit found")
    return out


def unhexlify(hexstr: bytes, /) -> bytes:
    """Binary data of hexadecimal representation."""
    return a2b_hex(hexstr)


def b2a_base64(data: bytes, /, *, newline: bool = True) -> bytes:
    """Base64-code line of data."""
    return _base64_text(data, newline)


def a2b_base64(data: bytes, /, *, strict_mode: bool = False) -> bytes:
    """Decode a line of base64 data."""
    whole = _base64_data(data)
    done = len(whole) // 3 * 4
    if done == len(data):
        return whole
    # (the end, or what comes from the first group with another character on)
    out = bytearray(whole)
    quad = 0  # the position in the group of four
    left = 0
    pads = 0
    for i in range(done, len(data)):
        c = data[i]
        if c == 61:  # =
            pads += 1
            if (quad >= 2 and quad + pads <= 4) or not strict_mode:
                continue
            if quad == 1:
                break  # the error is the number of data characters
            raise Error("Leading padding not allowed" if i == 0 else "Excess padding not allowed")
        v = _BASE64_VALUES[c]
        if v >= 64:
            if strict_mode:
                raise Error("Only base64 data is allowed")
            continue
        if strict_mode and pads:
            if quad + pads == 4:
                raise Error("Excess data after padding")
            raise Error("Discontinuous padding not allowed")
        pads = 0
        if quad == 0:
            quad = 1
            left = v
        elif quad == 1:
            quad = 2
            out.append((left << 2 | v >> 4) & 255)
            left = v & 15
        elif quad == 2:
            quad = 3
            out.append((left << 4 | v >> 2) & 255)
            left = v & 3
        else:
            quad = 0
            out.append((left << 6 | v) & 255)
            left = 0
    if quad == 1:
        raise Error("Invalid base64-encoded string: number of data characters "
                    f"({len(out) // 3 * 4 + 1}) cannot be 1 more than a multiple of 4")
    if quad and quad + pads < 4:
        raise Error("Incorrect padding")
    return bytes(out)


def _crc_table() -> list[int]:
    table: list[int] = []
    for n in range(256):
        c = n
        for k in range(8):
            c = 0xEDB88320 ^ (c >> 1) if c & 1 else c >> 1
        table.append(c)
    return table


_CRC = _crc_table()


def crc32(data: bytes, value: int = 0, /) -> int:
    """Compute CRC-32 incrementally."""
    crc = (value & 0xFFFFFFFF) ^ 0xFFFFFFFF
    for i in range(len(data)):
        crc = _CRC[(crc ^ data[i]) & 255] ^ (crc >> 8)
    return crc ^ 0xFFFFFFFF


def a2b_qp(data: bytes, header: bool = False) -> bytes:
    """Decode a string of qp-encoded data."""
    return _qp_data(data, header)


def b2a_qp(data: bytes, quotetabs: bool = False, istext: bool = True, header: bool = False) -> bytes:
    """Encode a string using quoted-printable encoding."""
    return _qp_text(data, quotetabs, istext, header)
