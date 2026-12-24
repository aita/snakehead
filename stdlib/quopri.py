# SPDX-License-Identifier: MIT AND PSF-2.0
"""Conversions to/from quoted-printable transport encoding as per RFC 1521.

Snakehead: encodestring() and decodestring() of bytes; encode() and decode() of files are not
there.

Adapted from CPython 3.14's Lib/quopri.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the two functions over binascii alone.
"""

import binascii

__all__ = ["decodestring", "encodestring"]


def encodestring(s: bytes, quotetabs: bool = False, header: bool = False) -> bytes:
    """Encode the bytes s in quoted-printable."""
    return binascii.b2a_qp(s, quotetabs, True, header)


def decodestring(s: bytes, header: bool = False) -> bytes:
    """Decode quoted-printable bytes."""
    return binascii.a2b_qp(s, header)
