# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
# mypy: disable-error-code="empty-body"
"""HMAC (Keyed-Hashing for Message Authentication) module.

Implements the HMAC algorithm as described by RFC 2104.

Snakehead: over hashlib. Keys and messages are bytes (bytes(b) of a bytearray b); digestmod is a name or a
function that makes a hash (hashlib.sha256). Not there: a module as digestmod, HMAC.blocksize.

This is CPython 3.14's Lib/hmac.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; its own Python version alone, without OpenSSL's and HACL*'s HMAC; the key's
pads by the runtime.
"""

import hashlib
from typing import Any

from snakehead import cpp

__all__ = ["HMAC", "compare_digest", "digest", "new"]


# hashlib's binding's (runtime/native/hashlib.cpp)
@cpp("snakehead::hashlib::same", raises=False, allocates=None)
def _same(a: bytes, b: bytes) -> bool: ...


@cpp("snakehead::hashlib::padded", raises=False, allocates="allocates bytes")
def _padded(key: bytes, size: int, xor: int) -> bytes: ...


def compare_digest(a: Any, b: Any, /) -> bool:
    """Return 'a == b'.

    This function uses an approach designed to prevent
    timing analysis, making it appropriate for cryptography.

    a and b must both be of the same type: either str (ASCII only),
    or any bytes-like object.

    Note: If a and b are of different lengths, or if an error occurs,
    a timing attack could theoretically reveal information about the
    types and lengths of a and b--but not their values.
    """
    if isinstance(a, str) and isinstance(b, str):
        if not a.isascii() or not b.isascii():
            raise TypeError("comparing strings with non-ASCII characters is not supported")
        return _same(a.encode(), b.encode())
    if isinstance(a, bytes) and isinstance(b, bytes):
        return _same(a, b)
    for x in (a, b):
        if not isinstance(x, (bytes, bytearray)):
            raise TypeError(f"a bytes-like object is required, not '{type(x).__name__}'")
    return _same(bytes(a), bytes(b))


def _hash(digestmod: Any, data: bytes = b"") -> hashlib._Hash:
    if isinstance(digestmod, str):
        return hashlib.new(digestmod, data)
    made: hashlib._Hash = digestmod(data)
    return made


class HMAC:
    """RFC 2104 HMAC class.  Also complies with RFC 4231.

    This supports the API for Cryptographic Hash Functions (PEP 247).
    """

    def __init__(self, key: bytes, msg: bytes | None = None, digestmod: Any = "") -> None:
        """Create a new HMAC object.

        key: bytes, key for the keyed hash object.
        msg: bytes, Initial input for the hash or None.
        digestmod: A hash name suitable for hashlib.new(). *OR*
                   A hashlib constructor returning a new hash object.

                   Required as of 3.8, despite its position after the optional
                   msg argument.  Passing it as a keyword argument is
                   recommended, though not required for legacy API reasons.
        """
        if not digestmod:
            raise TypeError("Missing required argument 'digestmod'.")
        self._outer: hashlib._Hash = _hash(digestmod)
        self._inner: hashlib._Hash = _hash(digestmod)
        self.digest_size: int = self._inner.digest_size
        self.block_size: int = self._inner.block_size
        if self.digest_size == 0:   # (a shake)
            raise ValueError("no reason supplied")
        if len(key) > self.block_size:
            key = _hash(digestmod, key).digest()
        self._outer.update(_padded(key, self.block_size, 0x5C))
        self._inner.update(_padded(key, self.block_size, 0x36))
        if msg is not None:
            self._inner.update(msg)

    @property
    def name(self) -> str:
        return f"hmac-{self._inner.name}"

    def update(self, msg: bytes) -> None:
        """Feed data from msg into this hashing object."""
        self._inner.update(msg)

    def copy(self) -> HMAC:
        """Return a separate copy of this hashing object.

        An update to this copy won't affect the original object.
        """
        other = HMAC(b"", None, self._inner.name)
        other._inner = self._inner.copy()
        other._outer = self._outer.copy()
        other.digest_size = self.digest_size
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
        """Like digest(), but returns a string of hexadecimal digits instead."""
        return self.digest().hex()


def new(key: bytes, msg: bytes | None = None, digestmod: Any = "") -> HMAC:
    """Create a new hashing object and return it.

    key: bytes, The starting key for the hash.
    msg: bytes, Initial input for the hash, or None.
    digestmod: A hash name suitable for hashlib.new(). *OR*
               A hashlib constructor returning a new hash object.

               Required as of 3.8, despite its position after the optional
               msg argument.  Passing it as a keyword argument is
               recommended, though not required for legacy API reasons.

    You can now feed arbitrary bytes into the object using its update()
    method, and can ask for the hash value at any time by calling its digest()
    or hexdigest() methods.
    """
    return HMAC(key, msg, digestmod)


def digest(key: bytes, msg: bytes, digest: Any) -> bytes:
    """Fast inline implementation of HMAC.

    key: bytes, The key for the keyed hash object.
    msg: bytes, Input message.
    digest: A hash name suitable for hashlib.new() for best performance. *OR*
            A hashlib constructor returning a new hash object.
    """
    return HMAC(key, msg, digest).digest()
