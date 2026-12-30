# SPDX-License-Identifier: MIT AND PSF-2.0
"""Base16, Base32, Base64 (RFC 3548), Base85 data encodings

Snakehead: of a bytes or a bytearray, and to decode a str of ASCII too; no memoryview or array. Not there: the functions
of files (encode, decode).

This is CPython 3.14's Lib/base64.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the alphabets changed byte by byte instead of through
translate tables; b32, a85 and b85 by integer arithmetic over lists.
"""

import binascii
from typing import Final

__all__ = ["encodebytes", "decodebytes", "b64encode", "b64decode", "b32encode", "b32decode",
           "b32hexencode", "b32hexdecode", "b16encode", "b16decode",
           "a85encode", "a85decode", "b85encode", "b85decode", "z85encode", "z85decode",
           "standard_b64encode", "standard_b64decode", "urlsafe_b64encode", "urlsafe_b64decode"]


def _swap(s: bytes, a: int, b: int, to_a: int, to_b: int) -> bytes:
    """s with the bytes a and b changed to to_a and to_b"""
    return s.translate(bytes.maketrans(bytes([b, a]), bytes([to_b, to_a])))


def _plain(s: bytes | bytearray) -> bytes:
    return bytes(s) if isinstance(s, bytearray) else s


def _bytes_from_decode_data(s: str | bytes | bytearray) -> bytes:
    if isinstance(s, str):
        if not s.isascii():
            raise ValueError("string argument should contain only ASCII characters")
        return s.encode("ascii")
    return bytes(s) if isinstance(s, bytearray) else s


def b64encode(s: bytes | bytearray, altchars: bytes | bytearray | None = None) -> bytes:
    """Encode the bytes-like object s using Base64 and return a bytes object."""
    encoded = binascii.b2a_base64(_plain(s), newline=False)
    if altchars is not None:
        others = _plain(altchars)
        assert len(others) == 2, repr(altchars)
        return _swap(encoded, 43, 47, others[0], others[1])
    return encoded


def b64decode(s: str | bytes | bytearray, altchars: str | bytes | bytearray | None = None, validate: bool = False) -> bytes:
    """Decode the Base64 encoded bytes-like object or ASCII string s."""
    data = _bytes_from_decode_data(s)
    if altchars is not None:
        others = _bytes_from_decode_data(altchars)
        assert len(others) == 2, repr(others)
        # (of two that are the same, the second's: as a table made from both has it)
        if others[0] == others[1]:
            data = _swap(data, others[0], others[1], 47, 47)
        else:
            data = _swap(data, others[0], others[1], 43, 47)
    return binascii.a2b_base64(data, strict_mode=validate)


def standard_b64encode(s: bytes | bytearray) -> bytes:
    """Encode bytes-like object s using the standard Base64 alphabet."""
    return b64encode(s)


def standard_b64decode(s: str | bytes | bytearray) -> bytes:
    """Decode bytes encoded with the standard Base64 alphabet."""
    return b64decode(s)


_urlsafe_encode_translation = bytes.maketrans(b"+/", b"-_")
_urlsafe_decode_translation = bytes.maketrans(b"-_", b"+/")


def urlsafe_b64encode(s: bytes | bytearray) -> bytes:
    """Encode bytes using the URL- and filesystem-safe Base64 alphabet."""
    return b64encode(s).translate(_urlsafe_encode_translation)


def urlsafe_b64decode(s: str | bytes | bytearray) -> bytes:
    """Decode bytes using the URL- and filesystem-safe Base64 alphabet."""
    return b64decode(_bytes_from_decode_data(s).translate(_urlsafe_decode_translation))


# Base32

_b32alphabet = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
_b32hexalphabet = b"0123456789ABCDEFGHIJKLMNOPQRSTUV"


def _b32encode(alphabet: bytes, data: bytes | bytearray) -> bytes:
    s = _plain(data)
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


def _b32decode(alphabet: bytes, data: str | bytes | bytearray, casefold: bool, map01: str | bytes | bytearray | None) -> bytes:
    s = _bytes_from_decode_data(data)
    rev = [-1] * 256
    for i in range(32):
        rev[alphabet[i]] = i
    if len(s) % 8:
        raise binascii.Error("Incorrect padding")
    # Handle section 2.4 zero and one mapping.
    if map01 is not None:
        one = _bytes_from_decode_data(map01)
        assert len(one) == 1, repr(one)
        s = _swap(s, 48, 49, 79, one[0])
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


def b32encode(s: bytes | bytearray) -> bytes:
    """Encode the bytes-like objects using base32 and return a bytes object."""
    return _b32encode(_b32alphabet, s)


def b32decode(s: str | bytes | bytearray, casefold: bool = False, map01: str | bytes | bytearray | None = None) -> bytes:
    """Decode the base32 encoded bytes-like object s."""
    return _b32decode(_b32alphabet, s, casefold, map01)


def b32hexencode(s: bytes | bytearray) -> bytes:
    """Encode the bytes-like objects using base32hex and return a bytes object."""
    return _b32encode(_b32hexalphabet, s)


def b32hexdecode(s: str | bytes | bytearray, casefold: bool = False) -> bytes:
    """Decode the base32hex encoded bytes-like object s."""
    return _b32decode(_b32hexalphabet, s, casefold, None)


# Base16

def b16encode(s: bytes | bytearray) -> bytes:
    """Encode the bytes-like object s using Base16 and return a bytes object."""
    return binascii.hexlify(_plain(s)).upper()


def b16decode(s: str | bytes | bytearray, casefold: bool = False) -> bytes:
    """Decode the Base16 encoded bytes-like object or ASCII string s."""
    data = _bytes_from_decode_data(s)
    if casefold:
        data = data.upper()
    if data.translate(None, b"0123456789ABCDEF"):
        raise binascii.Error("Non-base16 digit found")
    return binascii.unhexlify(data)


# Ascii85 and Base85

_a85alphabet = b"".join([bytes([i]) for i in range(33, 118)])
_b85alphabet = (b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
                b"abcdefghijklmnopqrstuvwxyz!#$%&()*+-;<=>?@^_`{|}~")
_z85alphabet = (b"0123456789abcdefghijklmnopqrstuvwxyz"
                b"ABCDEFGHIJKLMNOPQRSTUVWXYZ.-:+=^!/*?&<>()[]{}@%$#")
_A85START = b"<~"
_A85END = b"~>"
_A85SPACE = b" \t\n\r\v"  # (a variable: a default that a call of a85decode as a value finds)


def _85encode(b: bytes, chars: bytes, pad: bool, foldnuls: bool, foldspaces: bool) -> bytes:
    """Helper function for a85encode and b85encode"""
    padding = (-len(b)) % 4
    if padding:
        b = b + b"\0" * padding
    out = bytearray()
    for i in range(0, len(b), 4):
        word = b[i] << 24 | b[i + 1] << 16 | b[i + 2] << 8 | b[i + 3]
        # (the last word keeps its five digits where some are taken off)
        if foldnuls and word == 0 and not (padding and not pad and i + 4 == len(b)):
            out.append(122)
        elif foldspaces and word == 0x20202020:
            out.append(121)
        else:
            out.append(chars[word // 52200625])
            out.append(chars[word // 614125 % 85])
            out.append(chars[word // 7225 % 85])
            out.append(chars[word // 85 % 85])
            out.append(chars[word % 85])
    if padding and not pad:
        for i in range(padding):
            out.pop()
    return bytes(out)


def a85encode(b: bytes | bytearray, *, foldspaces: bool = False, wrapcol: int = 0, pad: bool = False, adobe: bool = False) -> bytes:
    """Encode bytes-like object b using Ascii85 and return a bytes object.

    foldspaces is an optional flag that uses the special short sequence 'y'
    instead of 4 consecutive spaces (ASCII 0x20) as supported by 'btoa'. This
    feature is not supported by the standard encoding used in PDF.

    If wrapcol is non-zero, insert a newline (b'\\n') character after at most
    every wrapcol characters.

    pad controls whether zero-padding applied to the end of the input
    is fully retained in the output encoding, as done by btoa,
    producing an exact multiple of 5 bytes of output.

    adobe controls whether the encoded byte sequence is framed with <~
    and ~>, as in a PostScript base-85 string literal.  Note that
    while ASCII85Decode streams in PDF documents must be terminated
    with ~>, they must not use a leading <~.
    """
    result = _85encode(_plain(b), _a85alphabet, pad, True, foldspaces)
    if adobe:
        result = _A85START + result
    if wrapcol:
        width = max(2 if adobe else 1, wrapcol)
        chunks = [result[i:i + width] for i in range(0, len(result), width)]
        if adobe:
            if len(chunks[-1]) + 2 > width:
                chunks.append(b"")
        result = b"\n".join(chunks)
    if adobe:
        result += _A85END
    return result


def a85decode(b: str | bytes | bytearray, *, foldspaces: bool = False, adobe: bool = False,
              ignorechars: bytes | bytearray = _A85SPACE) -> bytes:
    """Decode the Ascii85 encoded bytes-like object or ASCII string b.

    foldspaces is a flag that specifies whether the 'y' short sequence
    should be accepted as shorthand for 4 consecutive spaces (ASCII
    0x20).  This feature is not supported by the standard Ascii85
    encoding used in PDF and PostScript.

    adobe controls whether the <~ and ~> markers are present. While
    the leading <~ is not required, the input must end with ~>, or a
    ValueError is raised.

    ignorechars should be a byte string containing characters to ignore from the
    input. This should only contain whitespace characters, and by default
    contains all whitespace characters in ASCII.

    The result is returned as a bytes object.
    """
    data = _bytes_from_decode_data(b)
    if adobe:
        if not data.endswith(_A85END):
            raise ValueError(f"Ascii85 encoded byte sequences must end with {_A85END!r}")
        # Strip off start/end markers
        data = data[2:-2] if data.startswith(_A85START) else data[:-2]
    ignored = _plain(ignorechars)
    out = bytearray()
    acc = 0
    held = 0  # how many digits acc has
    # four digits more, which end the last tuple
    for i in range(len(data) + 4):
        x = data[i] if i < len(data) else 117
        if 33 <= x <= 117:
            acc = acc * 85 + (x - 33)
            held += 1
            if held == 5:
                if acc > 0xFFFFFFFF:
                    raise ValueError("Ascii85 overflow")
                out.append(acc >> 24)
                out.append(acc >> 16 & 255)
                out.append(acc >> 8 & 255)
                out.append(acc & 255)
                acc = 0
                held = 0
        elif x == 122:
            if held:
                raise ValueError("z inside Ascii85 5-tuple")
            out.extend(b"\0\0\0\0")
        elif foldspaces and x == 121:
            if held:
                raise ValueError("y inside Ascii85 5-tuple")
            out.extend(b"    ")
        elif x not in ignored:
            raise ValueError(f"Non-Ascii85 digit found: {chr(x)}")
    # Throw away the extra padding
    for i in range(4 - held):
        out.pop()
    return bytes(out)


def b85encode(b: bytes | bytearray, pad: bool = False) -> bytes:
    """Encode bytes-like object b in base85 format and return a bytes object.

    The input is padded with b'\0' so its length is a multiple of 4
    bytes before encoding.  If pad is true, all the resulting
    characters are retained in the output, which will always be a
    multiple of 5 bytes.
    """
    return _85encode(_plain(b), _b85alphabet, pad, False, False)


def _85decode(data: bytes, alphabet: bytes, name: str) -> bytes:
    rev = [-1] * 256
    for i in range(85):
        rev[alphabet[i]] = i
    padding = (-len(data)) % 5
    data = data + alphabet[84:] * padding
    out = bytearray()
    for i in range(0, len(data), 5):
        acc = 0
        for k in range(i, i + 5):
            v = rev[data[k]]
            if v < 0:
                raise ValueError(f"bad {name} character at position {k}")
            acc = acc * 85 + v
        if acc > 0xFFFFFFFF:
            raise ValueError(f"{name} overflow in hunk starting at byte {i}")
        out.append(acc >> 24)
        out.append(acc >> 16 & 255)
        out.append(acc >> 8 & 255)
        out.append(acc & 255)
    for i in range(padding):
        out.pop()
    return bytes(out)


def b85decode(b: str | bytes | bytearray) -> bytes:
    """Decode the base85-encoded bytes-like object or ASCII string b

    The result is returned as a bytes object.
    """
    return _85decode(_bytes_from_decode_data(b), _b85alphabet, "base85")


def z85encode(s: bytes | bytearray) -> bytes:
    """Encode bytes-like object b in z85 format and return a bytes object."""
    return _85encode(_plain(s), _z85alphabet, False, False, False)


def z85decode(s: str | bytes | bytearray) -> bytes:
    """Decode the z85-encoded bytes-like object or ASCII string b

    The result is returned as a bytes object.
    """
    return _85decode(_bytes_from_decode_data(s), _z85alphabet, "z85")


# Legacy interface.

_MAXBINSIZE: Final = 57


def encodebytes(s: bytes | bytearray) -> bytes:
    """Encode a bytestring into a bytes object containing multiple lines of base-64 data."""
    data = _plain(s)
    out = bytearray()
    for i in range(0, len(data), _MAXBINSIZE):
        out.extend(binascii.b2a_base64(data[i:i + _MAXBINSIZE]))
    return bytes(out)


def decodebytes(s: bytes | bytearray) -> bytes:
    """Decode a bytestring of base-64 data into a bytes object."""
    return binascii.a2b_base64(_plain(s))
