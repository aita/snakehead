# SPDX-License-Identifier: MIT AND PSF-2.0
"""Base16, Base32, Base64 (RFC 3548), Base85 data encodings

Snakehead: of bytes. A str is not decoded (write s.encode()), a bytearray not taken; altchars and
map01 are bytes (empty for none: passing None is not taken). Not there: a85, z85 and the functions of files (encode, decode).

This is CPython 3.14's Lib/base64.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; bytes alone; the alphabets changed byte by byte instead of through
translate tables; b32 and b85 by integer arithmetic over lists.
"""

import binascii
from typing import Final

__all__ = ["encodebytes", "decodebytes", "b64encode", "b64decode", "b32encode", "b32decode",
           "b32hexencode", "b32hexdecode", "b16encode", "b16decode", "b85encode", "b85decode",
           "standard_b64encode", "standard_b64decode", "urlsafe_b64encode", "urlsafe_b64decode"]


def _swap(s: bytes, a: int, b: int, to_a: int, to_b: int) -> bytes:
    """s with the bytes a and b changed to to_a and to_b"""
    out = bytearray()
    for i in range(len(s)):
        c = s[i]
        out.append(to_a if c == a else to_b if c == b else c)
    return bytes(out)


def b64encode(s: bytes, altchars: bytes = b"") -> bytes:
    """Encode the bytes-like object s using Base64 and return a bytes object."""
    encoded = binascii.b2a_base64(s, newline=False)
    if altchars:
        assert len(altchars) == 2
        return _swap(encoded, 43, 47, altchars[0], altchars[1])
    return encoded


def b64decode(s: bytes, altchars: bytes = b"", validate: bool = False) -> bytes:
    """Decode the Base64 encoded bytes-like object s."""
    if altchars:
        assert len(altchars) == 2
        s = _swap(s, altchars[0], altchars[1], 43, 47)
    return binascii.a2b_base64(s, strict_mode=validate)


def standard_b64encode(s: bytes) -> bytes:
    """Encode bytes-like object s using the standard Base64 alphabet."""
    return b64encode(s)


def standard_b64decode(s: bytes) -> bytes:
    """Decode bytes encoded with the standard Base64 alphabet."""
    return b64decode(s)


def urlsafe_b64encode(s: bytes) -> bytes:
    """Encode bytes using the URL- and filesystem-safe Base64 alphabet."""
    return _swap(b64encode(s), 43, 47, 45, 95)


def urlsafe_b64decode(s: bytes) -> bytes:
    """Decode bytes using the URL- and filesystem-safe Base64 alphabet."""
    return b64decode(_swap(s, 45, 95, 43, 47))


# Base32

_b32alphabet = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
_b32hexalphabet = b"0123456789ABCDEFGHIJKLMNOPQRSTUV"


def _b32encode(alphabet: bytes, s: bytes) -> bytes:
    leftover = len(s) % 5
    # Pad the last quantum with zero bits if necessary
    if leftover:
        s = s + b"\0" * (5 - leftover)
    encoded = bytearray()
    for i in range(0, len(s), 5):
        c = s[i] << 32 | s[i + 1] << 24 | s[i + 2] << 16 | s[i + 3] << 8 | s[i + 4]
        for shift in range(35, -1, -5):
            encoded.append(alphabet[(c >> shift) & 31])
    # Adjust for any leftover partial quanta
    pad = 0 if leftover == 0 else 6 if leftover == 1 else 4 if leftover == 2 else 3 if leftover == 3 else 1
    for i in range(len(encoded) - pad, len(encoded)):
        encoded[i] = 61
    return bytes(encoded)


def _b32decode(alphabet: bytes, s: bytes, casefold: bool, map01: bytes) -> bytes:
    rev = [-1] * 256
    for i in range(32):
        rev[alphabet[i]] = i
    if len(s) % 8:
        raise binascii.Error("Incorrect padding")
    # Handle section 2.4 zero and one mapping.
    if map01:
        assert len(map01) == 1
        s = _swap(s, 48, 49, 79, map01[0])
    if casefold:
        s = s.upper()
    # Strip off pad characters from the right.
    length = len(s)
    s = s.rstrip(b"=")
    padchars = length - len(s)
    # Now decode the full quanta
    decoded = bytearray()
    acc = 0
    for i in range(0, len(s), 8):
        acc = 0
        for k in range(i, min(i + 8, len(s))):
            v = rev[s[k]]
            if v < 0:
                raise binascii.Error("Non-base32 digit found")
            acc = (acc << 5) + v
        for shift in range(32, -1, -8):
            decoded.append((acc >> shift) & 255)
    # Process the last, partial quanta
    if length % 8 or padchars not in (0, 1, 3, 4, 6):
        raise binascii.Error("Incorrect padding")
    if padchars and decoded:
        acc <<= 5 * padchars
        leftover = (43 - 5 * padchars) // 8  # 1: 4, 3: 3, 4: 2, 6: 1
        for i in range(5):
            decoded.pop()
        for i in range(leftover):
            decoded.append((acc >> (32 - 8 * i)) & 255)
    return bytes(decoded)


def b32encode(s: bytes) -> bytes:
    """Encode the bytes-like objects using base32 and return a bytes object."""
    return _b32encode(_b32alphabet, s)


def b32decode(s: bytes, casefold: bool = False, map01: bytes = b"") -> bytes:
    """Decode the base32 encoded bytes-like object s."""
    return _b32decode(_b32alphabet, s, casefold, map01)


def b32hexencode(s: bytes) -> bytes:
    """Encode the bytes-like objects using base32hex and return a bytes object."""
    return _b32encode(_b32hexalphabet, s)


def b32hexdecode(s: bytes, casefold: bool = False) -> bytes:
    """Decode the base32hex encoded bytes-like object s."""
    return _b32decode(_b32hexalphabet, s, casefold, b"")


# Base16

def b16encode(s: bytes) -> bytes:
    """Encode the bytes-like object s using Base16 and return a bytes object."""
    return binascii.hexlify(s).upper()


def b16decode(s: bytes, casefold: bool = False) -> bytes:
    """Decode the Base16 encoded bytes-like object s."""
    if casefold:
        s = s.upper()
    for i in range(len(s)):
        c = s[i]
        if not (48 <= c <= 57 or 65 <= c <= 70):
            raise binascii.Error("Non-base16 digit found")
    return binascii.unhexlify(s)


# Base85

_b85alphabet = (b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
                       b"abcdefghijklmnopqrstuvwxyz!#$%&()*+-;<=>?@^_`{|}~")


def b85encode(b: bytes, pad: bool = False) -> bytes:
    """Encode bytes-like object b in base85 format and return a bytes object."""
    padding = (-len(b)) % 4
    if padding:
        b = b + b"\0" * padding
    out = bytearray()
    for i in range(0, len(b), 4):
        word = b[i] << 24 | b[i + 1] << 16 | b[i + 2] << 8 | b[i + 3]
        out.append(_b85alphabet[word // 52200625])
        out.append(_b85alphabet[word // 614125 % 85])
        out.append(_b85alphabet[word // 7225 % 85])
        out.append(_b85alphabet[word // 85 % 85])
        out.append(_b85alphabet[word % 85])
    if padding and not pad:
        for i in range(padding):
            out.pop()
    return bytes(out)


def b85decode(b: bytes) -> bytes:
    """Decode the base85-encoded bytes-like object b."""
    rev = [-1] * 256
    for i in range(85):
        rev[_b85alphabet[i]] = i
    padding = (-len(b)) % 5
    b = b + b"~" * padding
    out = bytearray()
    for i in range(0, len(b), 5):
        acc = 0
        for k in range(i, i + 5):
            v = rev[b[k]]
            if v < 0:
                raise ValueError(f"bad base85 character at position {k}")
            acc = acc * 85 + v
        if acc > 0xFFFFFFFF:
            raise ValueError(f"base85 overflow in hunk starting at byte {i}")
        for shift in range(24, -1, -8):
            out.append((acc >> shift) & 255)
    if padding:
        for i in range(padding):
            out.pop()
    return bytes(out)


# Legacy interface.

_MAXBINSIZE: Final = 57


def encodebytes(s: bytes) -> bytes:
    """Encode a bytestring into a bytes object containing multiple lines of base-64 data."""
    out = bytearray()
    for i in range(0, len(s), _MAXBINSIZE):
        out.extend(binascii.b2a_base64(s[i:i + _MAXBINSIZE]))
    return bytes(out)


def decodebytes(s: bytes) -> bytes:
    """Decode a bytestring of base-64 data into a bytes object."""
    return binascii.a2b_base64(s)
