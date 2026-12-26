# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""hashlib module - A common interface to many hash functions.

new(name, data=b'', **kwargs) - returns a new hash object implementing the
                                given hash function; initializing the hash
                                using the given binary data.

Named constructor functions are also available, these are faster
than using new(name):

md5(), sha1(), sha224(), sha256(), sha384(), sha512(), blake2b(), blake2s(),
sha3_224(), sha3_256(), sha3_384(), sha3_512(), shake_128(), and shake_256().

NOTE: If you want the adler32 or crc32 hash functions they are available in
the zlib module.

Hash objects have these methods:
 - update(data): Update the hash object with the bytes in data. Repeated calls
                 are equivalent to a single call with the concatenation of all
                 the arguments.
 - digest():     Return the digest of the bytes passed to the update() method
                 so far as a bytes object.
 - hexdigest():  Like digest() except the digest is returned as a string
                 of double length, containing only hexadecimal digits.
 - copy():       Return a copy (clone) of the hash object. This can be used to
                 efficiently compute the digests of data that share a common
                 initial substring.

Snakehead: HACL*, the C library that CPython carries for its own versions of these (runtime/native/hacl),
which snakehead build compiles into a program that imports this module (docs/design/native-libs.md). Data
is bytes (bytes(b) of a bytearray b). Every hash is a _Hash; blake2b and blake2s are functions, without
their classes' constants. Not there: the other hashes that OpenSSL has, scrypt().

The interface, the messages and the docstrings are CPython 3.14's Lib/hashlib.py, Modules/blake2module.c and
Modules/_hashopenssl.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: one class for all hashes, in Python over functions of the runtime's.
"""

from collections.abc import Callable
from typing import Any, Final, Protocol

from snakehead import cpp

__all__ = ["_BinaryFile", "_Hash", "algorithms_available", "algorithms_guaranteed", "blake2b", "blake2s", "md5", "new", "file_digest", "pbkdf2_hmac",
           "sha1", "sha224", "sha256", "sha384", "sha3_224", "sha3_256", "sha3_384", "sha3_512", "sha512",
           "shake_128", "shake_256"]


# The runtime's (runtime/include/snakehead/native.hpp). An Any is a hash; an algorithm is its place in _NAMES.


@cpp("snakehead::hashlib::open", allocates="allocates a hash")
def _open(algorithm: int) -> Any: ...


@cpp("snakehead::hashlib::open_blake2", allocates="allocates a hash")
def _open_blake2(big: bool, digest_size: int, key: bytes, salt: bytes, person: bytes, fanout: int, depth: int, leaf_size: int,
                 node_offset_high: int, node_offset_low: int, node_depth: int, inner_size: int, last_node: bool) -> Any: ...


@cpp("snakehead::hashlib::update", waits=True, allocates=None)
def _update(state: Any, data: bytes) -> None: ...


@cpp("snakehead::hashlib::digest", waits=True, allocates="allocates bytes")
def _digest(state: Any, length: int) -> bytes: ...


@cpp("snakehead::hashlib::copy", waits=True, allocates="allocates a hash")
def _copy(state: Any) -> Any: ...


@cpp("snakehead::hashlib::pbkdf2", waits=True, allocates="allocates bytes")
def _pbkdf2(algorithm: int, password: bytes, salt: bytes, iterations: int, dklen: int) -> bytes: ...


_NAMES: list[str] = ["md5", "sha1", "sha224", "sha256", "sha384", "sha512", "sha3_224", "sha3_256", "sha3_384", "sha3_512",
                     "shake_128", "shake_256", "blake2b", "blake2s"]
_DIGEST_SIZES: list[int] = [16, 20, 28, 32, 48, 64, 28, 32, 48, 64, 0, 0, 64, 32]
_BLOCK_SIZES: list[int] = [64, 64, 64, 64, 128, 128, 144, 136, 104, 72, 168, 136, 128, 64]
_SHAKE_128: Final = 10
_SHAKE_256: Final = 11
_BLAKE2B: Final = 12
_BLAKE2S: Final = 13

algorithms_guaranteed: set[str] = set(_NAMES)
algorithms_available: set[str] = set(_NAMES)


class _Hash:
    def __init__(self, algorithm: int, state: Any, digest_size: int) -> None:
        self._algorithm: int = algorithm
        self._state: Any = state
        self.name: str = _NAMES[algorithm]
        self.digest_size: int = digest_size
        self.block_size: int = _BLOCK_SIZES[algorithm]

    def update(self, data: bytes, /) -> None:
        """Update this hash object's state with the provided bytes."""
        _update(self._state, data)

    def digest(self, length: int | None = None, /) -> bytes:
        """Return the digest value as a bytes object. (length: a shake's alone, which needs it.)"""
        if self._algorithm == _SHAKE_128 or self._algorithm == _SHAKE_256:
            if length is None:
                raise TypeError("digest() missing required argument 'length' (pos 1)")
            if length < 0:
                raise ValueError("length must be non-negative")
            if length > 0xFFFFFFFF:
                raise OverflowError("length is too large")
            return _digest(self._state, length)
        if length is not None:
            raise TypeError("digest() takes no arguments (1 given)")
        return _digest(self._state, 0)

    def hexdigest(self, length: int | None = None, /) -> str:
        """Return the digest value as a string of hexadecimal digits. (length: a shake's alone, which needs it.)"""
        return self.digest(length).hex()

    def copy(self) -> _Hash:
        """Return a copy of the hash object."""
        return _Hash(self._algorithm, _copy(self._state), self.digest_size)

    def __repr__(self) -> str:
        return f"<{self.name} hashlib._Hash object>"


def _made(algorithm: int, data: bytes) -> _Hash:
    state = _open(algorithm)
    if data:
        _update(state, data)
    return _Hash(algorithm, state, _DIGEST_SIZES[algorithm])


# (usedforsecurity= is by keyword alone in CPython: here a function with such a parameter would be no value, and
# hmac.new(key, msg, hashlib.sha256) takes one)


def md5(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns an md5 hash object; optionally initialized with a string"""
    return _made(0, data)


def sha1(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a sha1 hash object; optionally initialized with a string"""
    return _made(1, data)


def sha224(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a sha224 hash object; optionally initialized with a string"""
    return _made(2, data)


def sha256(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a sha256 hash object; optionally initialized with a string"""
    return _made(3, data)


def sha384(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a sha384 hash object; optionally initialized with a string"""
    return _made(4, data)


def sha512(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a sha512 hash object; optionally initialized with a string"""
    return _made(5, data)


def sha3_224(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a sha3-224 hash object; optionally initialized with a string"""
    return _made(6, data)


def sha3_256(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a sha3-256 hash object; optionally initialized with a string"""
    return _made(7, data)


def sha3_384(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a sha3-384 hash object; optionally initialized with a string"""
    return _made(8, data)


def sha3_512(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a sha3-512 hash object; optionally initialized with a string"""
    return _made(9, data)


def shake_128(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a shake-128 variable hash object; optionally initialized with a string"""
    return _made(10, data)


def shake_256(data: bytes = b"", usedforsecurity: bool = True) -> _Hash:
    """Returns a shake-256 variable hash object; optionally initialized with a string"""
    return _made(11, data)


def _blake2(algorithm: int, data: bytes, digest_size: int, key: bytes, salt: bytes, person: bytes, fanout: int, depth: int,
            leaf_size: int, node_offset: int, node_depth: int, inner_size: int, last_node: bool) -> _Hash:
    big = algorithm == _BLAKE2B
    most = 64 if big else 32
    if digest_size <= 0 or digest_size > most:
        raise ValueError(f"digest_size for {'Blake2b' if big else 'Blake2s'} must be between 1 and {most} bytes, here it is {digest_size}")
    if len(salt) > most // 4:
        raise ValueError(f"maximum salt length is {most // 4} bytes")
    if len(person) > most // 4:
        raise ValueError(f"maximum person length is {most // 4} bytes")
    if fanout < 0 or fanout > 255:
        raise ValueError("fanout must be between 0 and 255")
    if depth <= 0 or depth > 255:
        raise ValueError("depth must be between 1 and 255")
    if leaf_size < 0 or node_offset < 0:
        raise ValueError("Cannot convert negative int")
    if leaf_size > 0xFFFFFFFF:
        raise OverflowError("leaf_size is too large")
    if node_offset >> (32 if big else 16) >> 32 > 0:   # (no literal of 2**64: an int may have 64 bits)
        raise OverflowError("node_offset is too large")
    if node_depth < 0 or node_depth > 255:
        raise ValueError("node_depth must be between 0 and 255")
    if inner_size < 0 or inner_size > most:
        raise ValueError(f"inner_size must be between 0 and is {most}")
    if len(key) > most:
        raise ValueError(f"maximum key length is {most} bytes")
    state = _open_blake2(big, digest_size, key, salt, person, fanout, depth, leaf_size,
                         node_offset >> 32, node_offset & 0xFFFFFFFF, node_depth, inner_size, last_node)
    if data:
        _update(state, data)
    return _Hash(algorithm, state, digest_size)


def blake2b(data: bytes = b"", *, digest_size: int = 64, key: bytes = b"", salt: bytes = b"", person: bytes = b"", fanout: int = 1,
            depth: int = 1, leaf_size: int = 0, node_offset: int = 0, node_depth: int = 0, inner_size: int = 0,
            last_node: bool = False, usedforsecurity: bool = True) -> _Hash:
    """Return a new BLAKE2b hash object."""
    return _blake2(12, data, digest_size, key, salt, person, fanout, depth, leaf_size, node_offset, node_depth, inner_size, last_node)


def blake2s(data: bytes = b"", *, digest_size: int = 32, key: bytes = b"", salt: bytes = b"", person: bytes = b"", fanout: int = 1,
            depth: int = 1, leaf_size: int = 0, node_offset: int = 0, node_depth: int = 0, inner_size: int = 0,
            last_node: bool = False, usedforsecurity: bool = True) -> _Hash:
    """Return a new BLAKE2s hash object."""
    return _blake2(13, data, digest_size, key, salt, person, fanout, depth, leaf_size, node_offset, node_depth, inner_size, last_node)


def _number_of(name: str) -> int:
    """the algorithm of a name, or of SHA256 and the like, which are names too"""
    known = name.lower() if name in ["MD5", "SHA1", "SHA224", "SHA256", "SHA384", "SHA512"] else name
    if known not in _NAMES:
        raise ValueError("unsupported hash type " + name)
    return _NAMES.index(known)


def new(name: str, data: bytes = b"", *, usedforsecurity: bool = True) -> _Hash:
    """new(name, data=b'') - Return a new hashing object using the named algorithm;
    optionally initialized with data (which must be a bytes-like object).
    """
    return _made(_number_of(name), data)


class _BinaryFile(Protocol):
    """What file_digest() reads of a file."""

    def readinto(self, buffer: bytearray, /) -> int: ...

    def readable(self) -> bool: ...


def file_digest(fileobj: _BinaryFile, digest: str | Callable[[], _Hash], /) -> _Hash:
    """Hash the contents of a file-like object. Returns a digest object.

    *fileobj* must be a file-like object opened for reading in binary mode.
    It accepts file objects from open() and io.BytesIO().

    *digest* must either be a hash algorithm name as a *str*, a hash
    constructor, or a callable that returns a hash object.
    """
    made = new(digest) if isinstance(digest, str) else digest()
    if not fileobj.readable():
        raise ValueError("the file is not a file-like object in binary reading mode.")
    buffer = bytearray(262144)
    while True:
        size = fileobj.readinto(buffer)
        if size == 0:
            return made
        made.update(bytes(buffer) if size == len(buffer) else bytes(buffer[:size]))


def pbkdf2_hmac(hash_name: str, password: bytes, salt: bytes, iterations: int, dklen: int | None = None) -> bytes:
    """Password based key derivation function 2 (PKCS #5 v2.0) with HMAC as pseudorandom function."""
    algorithm = _number_of(hash_name)
    if algorithm >= _SHAKE_128:
        raise ValueError("unsupported hash type " + hash_name)
    if iterations > 0x7FFFFFFFFFFFFFFF:
        raise OverflowError("Python int too large to convert to C long")
    if iterations < 1:
        raise ValueError("iteration value must be greater than 0.")
    length = _DIGEST_SIZES[algorithm] if dklen is None else dklen
    if length < 1:
        raise ValueError("key length must be greater than 0.")
    if length > 0x7FFFFFFF:
        raise OverflowError("key length is too great.")
    return _pbkdf2(algorithm, password, salt, iterations, length)
