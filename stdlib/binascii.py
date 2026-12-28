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


from typing import Final

from snakehead.pragma import cpp

__all__ = ["Error", "Incomplete", "a2b_base64", "a2b_hex", "a2b_qp", "b2a_base64", "b2a_hex", "b2a_qp", "crc32", "hexlify",
           "unhexlify"]


class Error(ValueError):
    pass


class Incomplete(Exception):
    pass


_HEX = b"0123456789abcdef"
_HEX_UPPER = b"0123456789ABCDEF"


# the loops over whole strings, which the runtime has (snakehead/bytes.hpp says what each gives)
@cpp("snakehead::binascii::hex_text", raises=False, allocates="allocates a bytes")
def _hex_text(data: bytes, /) -> bytes: ...


@cpp("snakehead::binascii::hex_data", raises=False, allocates="allocates a bytes")
def _hex_data(text: bytes, /) -> bytes: ...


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
    out = bytearray()
    at = 0
    n = len(data)
    while at < n:
        c = data[at]
        if c == 61:  # =
            at += 1
            if at >= n:
                break
            c = data[at]
            if c == 10 or c == 13:  # a soft line break
                if c != 10:
                    while at < n and data[at] != 10:
                        at += 1
                if at < n:
                    at += 1
            elif c == 61:  # (a broken case from a broken qp)
                out.append(61)
                at += 1
            elif at + 1 < n and _hex_value(c) >= 0 and _hex_value(data[at + 1]) >= 0:
                out.append(_hex_value(c) << 4 | _hex_value(data[at + 1]))
                at += 2
            else:
                out.append(61)
        elif header and c == 95:  # _
            out.append(32)
            at += 1
        else:
            out.append(c)
            at += 1
    return bytes(out)


def _hex_value(c: int) -> int:
    if 48 <= c <= 57:
        return c - 48
    if 65 <= c <= 70:
        return c - 55
    if 97 <= c <= 102:
        return c - 87
    return -1


_MAXLINE: Final = 76


def _must_quote(data: bytes, at: int, linelen: int, quotetabs: bool, istext: bool, header: bool) -> bool:
    c = data[at]
    n = len(data)
    return (c > 126 or c == 61 or (header and c == 95)
            or (c == 46 and linelen == 0 and (at + 1 == n or data[at + 1] == 10 or data[at + 1] == 13 or data[at + 1] == 0))
            or (not istext and (c == 13 or c == 10))
            or ((c == 9 or c == 32) and at + 1 == n)
            or (c < 33 and c != 13 and c != 10 and (quotetabs or (c != 9 and c != 32))))


def _quoted(out: bytearray, c: int) -> None:
    out.append(61)
    out.append(_HEX_UPPER[c >> 4])
    out.append(_HEX_UPPER[c & 15])


def _soft_break(out: bytearray, crlf: bool) -> None:
    out.append(61)
    if crlf:
        out.append(13)
    out.append(10)


def b2a_qp(data: bytes, quotetabs: bool = False, istext: bool = True, header: bool = False) -> bytes:
    """Encode a string using quoted-printable encoding."""
    n = len(data)
    first = data.find(b"\n")
    # the line ends follow the first one's
    crlf = first > 0 and data[first - 1] == 13
    out = bytearray()
    at = 0
    linelen = 0
    while at < n:
        c = data[at]
        if _must_quote(data, at, linelen, quotetabs, istext, header):
            if linelen + 3 >= _MAXLINE:
                _soft_break(out, crlf)
                linelen = 0
            _quoted(out, c)
            at += 1
            linelen += 3
        elif istext and (c == 10 or (at + 1 < n and c == 13 and data[at + 1] == 10)):
            linelen = 0
            # protect against whitespace at the end of a line
            if len(out) and (out[-1] == 32 or out[-1] == 9):
                last = out.pop()
                _quoted(out, last)
            if crlf:
                out.append(13)
            out.append(10)
            at += 2 if c == 13 else 1
        else:
            if at + 1 != n and data[at + 1] != 10 and linelen + 1 >= _MAXLINE:
                _soft_break(out, crlf)
                linelen = 0
            linelen += 1
            out.append(95 if header and c == 32 else c)
            at += 1
    return bytes(out)
