# SPDX-License-Identifier: MIT AND PSF-2.0
"""HMAC (Keyed-Hashing for Message Authentication) module.

Implements the HMAC algorithm as described by RFC 2104.

Snakehead: digestmod is a hash's name ("sha256"), not a function such as hashlib.sha256 (which
has a keyword-only parameter, and a union of a str and a function is not taken); of bytes and
bytearray. compare_digest() compares all the items whatever differs, but the program it is part
of promises no constant time.

Adapted from CPython 3.14's Lib/hmac.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; over stdlib/hashlib.py alone.
"""

import hashlib

__all__ = ["HMAC", "compare_digest", "digest", "new"]


class HMAC:
    """RFC 2104 HMAC class.  Also complies with RFC 4231."""

    def __init__(self, key: bytes | bytearray, msg: bytes | bytearray | None = None, digestmod: str = "") -> None:
        """Create a new HMAC object.

        key: bytes or buffer, key for the keyed hash object.
        msg: bytes or buffer, Initial input for the hash or None.
        digestmod: A hash name suitable for hashlib.new().
        """
        if not digestmod:
            raise TypeError("Missing required argument 'digestmod'.")
        inner = hashlib.new(digestmod)
        outer = hashlib.new(digestmod)
        size = inner.block_size
        material = bytes(key) if isinstance(key, bytearray) else key
        if len(material) > size:
            material = hashlib.new(digestmod, material).digest()
        padded = material + bytes(size - len(material))
        inner.update(bytes([b ^ 0x36 for b in padded]))
        outer.update(bytes([b ^ 0x5C for b in padded]))
        if msg is not None:
            inner.update(msg)
        self._inner = inner
        self._outer = outer
        self.digest_size = inner.digest_size
        self.block_size = size

    @property
    def name(self) -> str:
        return "hmac-" + self._inner.name

    def update(self, msg: bytes | bytearray) -> None:
        """Feed data from msg into this hashing object."""
        self._inner.update(msg)

    def copy(self) -> "HMAC":
        """Return a separate copy of this hashing object.

        An update to this copy won't affect the original object.
        """
        other = HMAC(b"", digestmod=self._inner.name)
        other._inner = self._inner.copy()
        other._outer = self._outer.copy()
        return other

    def digest(self) -> bytes:
        """Return the hash value of this hashing object.

        This returns the hmac value as bytes.  The object is
        not altered in any way by this function; you can continue
        updating the object after calling this function.
        """
        h = self._outer.copy()
        h.update(self._inner.digest())
        return h.digest()

    def hexdigest(self) -> str:
        """Like digest(), but returns a string of hexadecimal digits instead.
        """
        return self.digest().hex()


def new(key: bytes | bytearray, msg: bytes | bytearray | None = None, digestmod: str = "") -> HMAC:
    """Create a new hashing object and return it.

    key: bytes or buffer, The starting key for the hash.
    msg: bytes or buffer, Initial input for the hash, or None.
    digestmod: A hash name suitable for hashlib.new().

    You can now feed arbitrary bytes into the object using its update()
    method, and can ask for the hash value at any time by calling its digest()
    or hexdigest() methods.
    """
    return HMAC(key, msg, digestmod)


def digest(key: bytes | bytearray, msg: bytes | bytearray, digest: str) -> bytes:
    """Fast inline implementation of HMAC.

    key: bytes or buffer, The key for the keyed hash object.
    msg: bytes or buffer, Input message.
    digest: A hash name suitable for hashlib.new().
    """
    return HMAC(key, msg, digest).digest()


def compare_digest(a: str | bytes, b: str | bytes) -> bool:
    """Return 'a == b'.

    This function uses an approach designed to prevent timing analysis by avoiding
    content-based short circuiting behaviour.
    """
    if isinstance(a, str):
        if not isinstance(b, str):
            raise TypeError("a bytes-like object is required, not 'str'")
        if not (a.isascii() and b.isascii()):
            raise TypeError("comparing strings with non-ASCII characters is not supported")
        return _compare(a.encode(), b.encode())
    if isinstance(b, str):
        raise TypeError("a bytes-like object is required, not 'str'")
    return _compare(a, b)


def _compare(a: bytes, b: bytes) -> bool:
    # every item of b is read, whatever differs; the lengths are not hidden
    result = 0 if len(a) == len(b) else 1
    other = a if len(a) == len(b) else b
    for i in range(len(b)):
        result |= other[i] ^ b[i]
    return result == 0
