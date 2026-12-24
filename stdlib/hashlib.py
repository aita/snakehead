# SPDX-License-Identifier: MIT AND PSF-2.0
"""Secure hashes and message digests: md5, sha1, sha224, sha256, sha384, sha512, new() and
pbkdf2_hmac().

Snakehead: the digests of FIPS 180-4 and RFC 1321 written in the subset (CPython's are C, and
several times faster); of bytes and bytearray. No sha3, shake, blake2, scrypt or file_digest.

The public functions' docstrings are CPython 3.14's.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""

from snakehead import u32, u64

__all__ = ["HASH", "algorithms_available", "algorithms_guaranteed", "md5", "new", "pbkdf2_hmac", "sha1",
           "sha224", "sha256", "sha384", "sha512"]

algorithms_guaranteed = {"md5", "sha1", "sha224", "sha256", "sha384", "sha512"}
algorithms_available = {"md5", "sha1", "sha224", "sha256", "sha384", "sha512"}

_MD5_T = [
    u32(0xd76aa478), u32(0xe8c7b756), u32(0x242070db), u32(0xc1bdceee), u32(0xf57c0faf), u32(0x4787c62a),
    u32(0xa8304613), u32(0xfd469501), u32(0x698098d8), u32(0x8b44f7af), u32(0xffff5bb1), u32(0x895cd7be),
    u32(0x6b901122), u32(0xfd987193), u32(0xa679438e), u32(0x49b40821), u32(0xf61e2562), u32(0xc040b340),
    u32(0x265e5a51), u32(0xe9b6c7aa), u32(0xd62f105d), u32(0x02441453), u32(0xd8a1e681), u32(0xe7d3fbc8),
    u32(0x21e1cde6), u32(0xc33707d6), u32(0xf4d50d87), u32(0x455a14ed), u32(0xa9e3e905), u32(0xfcefa3f8),
    u32(0x676f02d9), u32(0x8d2a4c8a), u32(0xfffa3942), u32(0x8771f681), u32(0x6d9d6122), u32(0xfde5380c),
    u32(0xa4beea44), u32(0x4bdecfa9), u32(0xf6bb4b60), u32(0xbebfbc70), u32(0x289b7ec6), u32(0xeaa127fa),
    u32(0xd4ef3085), u32(0x04881d05), u32(0xd9d4d039), u32(0xe6db99e5), u32(0x1fa27cf8), u32(0xc4ac5665),
    u32(0xf4292244), u32(0x432aff97), u32(0xab9423a7), u32(0xfc93a039), u32(0x655b59c3), u32(0x8f0ccc92),
    u32(0xffeff47d), u32(0x85845dd1), u32(0x6fa87e4f), u32(0xfe2ce6e0), u32(0xa3014314), u32(0x4e0811a1),
    u32(0xf7537e82), u32(0xbd3af235), u32(0x2ad7d2bb), u32(0xeb86d391),
]
_MD5_S = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
]
_K256 = [
    u32(0x428a2f98), u32(0x71374491), u32(0xb5c0fbcf), u32(0xe9b5dba5), u32(0x3956c25b), u32(0x59f111f1),
    u32(0x923f82a4), u32(0xab1c5ed5), u32(0xd807aa98), u32(0x12835b01), u32(0x243185be), u32(0x550c7dc3),
    u32(0x72be5d74), u32(0x80deb1fe), u32(0x9bdc06a7), u32(0xc19bf174), u32(0xe49b69c1), u32(0xefbe4786),
    u32(0x0fc19dc6), u32(0x240ca1cc), u32(0x2de92c6f), u32(0x4a7484aa), u32(0x5cb0a9dc), u32(0x76f988da),
    u32(0x983e5152), u32(0xa831c66d), u32(0xb00327c8), u32(0xbf597fc7), u32(0xc6e00bf3), u32(0xd5a79147),
    u32(0x06ca6351), u32(0x14292967), u32(0x27b70a85), u32(0x2e1b2138), u32(0x4d2c6dfc), u32(0x53380d13),
    u32(0x650a7354), u32(0x766a0abb), u32(0x81c2c92e), u32(0x92722c85), u32(0xa2bfe8a1), u32(0xa81a664b),
    u32(0xc24b8b70), u32(0xc76c51a3), u32(0xd192e819), u32(0xd6990624), u32(0xf40e3585), u32(0x106aa070),
    u32(0x19a4c116), u32(0x1e376c08), u32(0x2748774c), u32(0x34b0bcb5), u32(0x391c0cb3), u32(0x4ed8aa4a),
    u32(0x5b9cca4f), u32(0x682e6ff3), u32(0x748f82ee), u32(0x78a5636f), u32(0x84c87814), u32(0x8cc70208),
    u32(0x90befffa), u32(0xa4506ceb), u32(0xbef9a3f7), u32(0xc67178f2),
]
_K512 = [
    u64(0x428a2f98d728ae22), u64(0x7137449123ef65cd), u64(0xb5c0fbcfec4d3b2f), u64(0xe9b5dba58189dbbc),
    u64(0x3956c25bf348b538), u64(0x59f111f1b605d019), u64(0x923f82a4af194f9b), u64(0xab1c5ed5da6d8118),
    u64(0xd807aa98a3030242), u64(0x12835b0145706fbe), u64(0x243185be4ee4b28c), u64(0x550c7dc3d5ffb4e2),
    u64(0x72be5d74f27b896f), u64(0x80deb1fe3b1696b1), u64(0x9bdc06a725c71235), u64(0xc19bf174cf692694),
    u64(0xe49b69c19ef14ad2), u64(0xefbe4786384f25e3), u64(0x0fc19dc68b8cd5b5), u64(0x240ca1cc77ac9c65),
    u64(0x2de92c6f592b0275), u64(0x4a7484aa6ea6e483), u64(0x5cb0a9dcbd41fbd4), u64(0x76f988da831153b5),
    u64(0x983e5152ee66dfab), u64(0xa831c66d2db43210), u64(0xb00327c898fb213f), u64(0xbf597fc7beef0ee4),
    u64(0xc6e00bf33da88fc2), u64(0xd5a79147930aa725), u64(0x06ca6351e003826f), u64(0x142929670a0e6e70),
    u64(0x27b70a8546d22ffc), u64(0x2e1b21385c26c926), u64(0x4d2c6dfc5ac42aed), u64(0x53380d139d95b3df),
    u64(0x650a73548baf63de), u64(0x766a0abb3c77b2a8), u64(0x81c2c92e47edaee6), u64(0x92722c851482353b),
    u64(0xa2bfe8a14cf10364), u64(0xa81a664bbc423001), u64(0xc24b8b70d0f89791), u64(0xc76c51a30654be30),
    u64(0xd192e819d6ef5218), u64(0xd69906245565a910), u64(0xf40e35855771202a), u64(0x106aa07032bbd1b8),
    u64(0x19a4c116b8d2d0c8), u64(0x1e376c085141ab53), u64(0x2748774cdf8eeb99), u64(0x34b0bcb5e19b48a8),
    u64(0x391c0cb3c5c95a63), u64(0x4ed8aa4ae3418acb), u64(0x5b9cca4f7763e373), u64(0x682e6ff3d6b2b8a3),
    u64(0x748f82ee5defb2fc), u64(0x78a5636f43172f60), u64(0x84c87814a1f0ab72), u64(0x8cc702081a6439ec),
    u64(0x90befffa23631e28), u64(0xa4506cebde82bde9), u64(0xbef9a3f7b2c67915), u64(0xc67178f2e372532b),
    u64(0xca273eceea26619c), u64(0xd186b8c721c0c207), u64(0xeada7dd6cde0eb1e), u64(0xf57d4f7fee6ed178),
    u64(0x06f067aa72176fba), u64(0x0a637dc5a2c898a6), u64(0x113f9804bef90dae), u64(0x1b710b35131c471b),
    u64(0x28db77f523047d84), u64(0x32caab7b40c72493), u64(0x3c9ebe0a15c9bebc), u64(0x431d67c49c100d4c),
    u64(0x4cc5d4becb3e42b6), u64(0x597f299cfc657e2a), u64(0x5fcb6fab3ad6faec), u64(0x6c44198c4a475817),
]


class HASH:
    """A hash in progress: update() it with the data, then digest() or hexdigest()."""

    def __init__(self, name: str, digest_size: int, block_size: int) -> None:
        self.name = name
        self.digest_size = digest_size
        self.block_size = block_size
        self._tail = bytearray()  # the bytes of a block not yet full
        self._length = 0

    def update(self, data: bytes | bytearray, /) -> None:
        """Update this hash object's state with the provided bytes."""
        chunk = bytes(data) if isinstance(data, bytearray) else data
        size = self.block_size
        self._length += len(chunk)
        at = 0
        if self._tail:
            at = min(size - len(self._tail), len(chunk))
            self._tail.extend(chunk[:at])
            if len(self._tail) < size:
                return
            self._compress(bytes(self._tail), 0)
            self._tail.clear()
        while at + size <= len(chunk):
            self._compress(chunk, at)
            at += size
        self._tail.extend(chunk[at:])

    def _compress(self, block: bytes, at: int) -> None:
        raise NotImplementedError

    def _words(self) -> bytes:
        """the state, as the digest's bytes"""
        raise NotImplementedError

    def _final(self, length_bytes: int, big: bool) -> bytes:
        """the digest of what was given: the padded end is compressed in a copy"""
        h = self.copy()
        size = h.block_size
        pad = bytearray(h._tail)
        pad.append(0x80)
        while len(pad) % size != size - length_bytes:
            pad.append(0)
        bits = h._length * 8
        for i in range(length_bytes):
            shift = 8 * (length_bytes - 1 - i) if big else 8 * i
            pad.append((bits >> shift) & 255 if shift < 64 else 0)
        block = bytes(pad)
        at = 0
        while at < len(block):
            h._compress(block, at)
            at += size
        return h._words()

    def _copy_into(self, other: "HASH") -> None:
        other._tail = bytearray(self._tail)
        other._length = self._length

    def copy(self) -> "HASH":
        """Return a copy of the hash object."""
        raise NotImplementedError

    def digest(self) -> bytes:
        """Return the digest value as a bytes object."""
        raise NotImplementedError

    def hexdigest(self) -> str:
        """Return the digest value as a string of hexadecimal digits."""
        return self.digest().hex()


def _be32(block: bytes, i: int) -> u32:
    return u32(block[i] << 24 | block[i + 1] << 16 | block[i + 2] << 8 | block[i + 3])


def _rol(x: u32, n: int) -> u32:
    return (x << n) | (x >> (32 - n))


def _ror(x: u32, n: int) -> u32:
    return (x >> n) | (x << (32 - n))


def _ror64(x: u64, n: int) -> u64:
    return (x >> n) | (x << (64 - n))


def _put32(out: bytearray, x: u32, big: bool) -> None:
    v = int(x)
    for i in range(4):
        out.append((v >> (8 * (3 - i) if big else 8 * i)) & 255)


class _MD5(HASH):
    def __init__(self) -> None:
        super().__init__("md5", 16, 64)
        self._h = [u32(0x67452301), u32(0xEFCDAB89), u32(0x98BADCFE), u32(0x10325476)]
        self._w = [u32(0)] * 16

    def _compress(self, block: bytes, at: int) -> None:
        w = self._w
        for t in range(16):
            i = at + 4 * t
            w[t] = u32(block[i] | block[i + 1] << 8 | block[i + 2] << 16 | block[i + 3] << 24)
        a, b, c, d = self._h[0], self._h[1], self._h[2], self._h[3]
        for t in range(64):
            if t < 16:
                f = (b & c) | (~b & d)
                g = t
            elif t < 32:
                f = (d & b) | (~d & c)
                g = (5 * t + 1) % 16
            elif t < 48:
                f = b ^ c ^ d
                g = (3 * t + 5) % 16
            else:
                f = c ^ (b | ~d)
                g = (7 * t) % 16
            f = f + a + _MD5_T[t] + w[g]
            a = d
            d = c
            c = b
            b = b + _rol(f, _MD5_S[t])
        self._h[0] += a
        self._h[1] += b
        self._h[2] += c
        self._h[3] += d

    def _words(self) -> bytes:
        out = bytearray()
        for x in self._h:
            _put32(out, x, False)
        return bytes(out)

    def copy(self) -> HASH:
        h = _MD5()
        self._copy_into(h)
        h._h = self._h.copy()
        return h

    def digest(self) -> bytes:
        return self._final(8, False)


class _SHA1(HASH):
    def __init__(self) -> None:
        super().__init__("sha1", 20, 64)
        self._h = [u32(0x67452301), u32(0xEFCDAB89), u32(0x98BADCFE), u32(0x10325476), u32(0xC3D2E1F0)]
        self._w = [u32(0)] * 80

    def _compress(self, block: bytes, at: int) -> None:
        w = self._w
        for t in range(16):
            w[t] = _be32(block, at + 4 * t)
        for t in range(16, 80):
            w[t] = _rol(w[t - 3] ^ w[t - 8] ^ w[t - 14] ^ w[t - 16], 1)
        a, b, c, d, e = self._h[0], self._h[1], self._h[2], self._h[3], self._h[4]
        for t in range(80):
            if t < 20:
                f = (b & c) | (~b & d)
                k = u32(0x5A827999)
            elif t < 40:
                f = b ^ c ^ d
                k = u32(0x6ED9EBA1)
            elif t < 60:
                f = (b & c) | (b & d) | (c & d)
                k = u32(0x8F1BBCDC)
            else:
                f = b ^ c ^ d
                k = u32(0xCA62C1D6)
            temp = _rol(a, 5) + f + e + k + w[t]
            e = d
            d = c
            c = _rol(b, 30)
            b = a
            a = temp
        self._h[0] += a
        self._h[1] += b
        self._h[2] += c
        self._h[3] += d
        self._h[4] += e

    def _words(self) -> bytes:
        out = bytearray()
        for x in self._h:
            _put32(out, x, True)
        return bytes(out)

    def copy(self) -> HASH:
        h = _SHA1()
        self._copy_into(h)
        h._h = self._h.copy()
        return h

    def digest(self) -> bytes:
        return self._final(8, True)


class _SHA256(HASH):
    """sha256, and sha224: the same with another start and a shorter digest"""

    def __init__(self, name: str, digest_size: int, start: list[u32]) -> None:
        super().__init__(name, digest_size, 64)
        self._h = start
        self._w = [u32(0)] * 64

    def _compress(self, block: bytes, at: int) -> None:
        w = self._w
        for t in range(16):
            w[t] = _be32(block, at + 4 * t)
        for t in range(16, 64):
            x = w[t - 15]
            y = w[t - 2]
            w[t] = (w[t - 16] + (_ror(x, 7) ^ _ror(x, 18) ^ (x >> 3)) + w[t - 7]
                    + (_ror(y, 17) ^ _ror(y, 19) ^ (y >> 10)))
        s = self._h
        a, b, c, d, e, f, g, h = s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]
        for t in range(64):
            t1 = h + (_ror(e, 6) ^ _ror(e, 11) ^ _ror(e, 25)) + ((e & f) ^ (~e & g)) + _K256[t] + w[t]
            t2 = (_ror(a, 2) ^ _ror(a, 13) ^ _ror(a, 22)) + ((a & b) ^ (a & c) ^ (b & c))
            h = g
            g = f
            f = e
            e = d + t1
            d = c
            c = b
            b = a
            a = t1 + t2
        s[0] += a
        s[1] += b
        s[2] += c
        s[3] += d
        s[4] += e
        s[5] += f
        s[6] += g
        s[7] += h

    def _words(self) -> bytes:
        out = bytearray()
        for i in range(self.digest_size // 4):
            _put32(out, self._h[i], True)
        return bytes(out)

    def copy(self) -> HASH:
        h = _SHA256(self.name, self.digest_size, self._h.copy())
        self._copy_into(h)
        return h

    def digest(self) -> bytes:
        return self._final(8, True)


class _SHA512(HASH):
    """sha512, and sha384"""

    def __init__(self, name: str, digest_size: int, start: list[u64]) -> None:
        super().__init__(name, digest_size, 128)
        self._h = start
        self._w = [u64(0)] * 80

    def _compress(self, block: bytes, at: int) -> None:
        w = self._w
        for t in range(16):
            i = at + 8 * t
            w[t] = (u64(int(_be32(block, i))) << 32) | u64(int(_be32(block, i + 4)))
        for t in range(16, 80):
            x = w[t - 15]
            y = w[t - 2]
            w[t] = (w[t - 16] + (_ror64(x, 1) ^ _ror64(x, 8) ^ (x >> 7)) + w[t - 7]
                    + (_ror64(y, 19) ^ _ror64(y, 61) ^ (y >> 6)))
        s = self._h
        a, b, c, d, e, f, g, h = s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]
        for t in range(80):
            t1 = h + (_ror64(e, 14) ^ _ror64(e, 18) ^ _ror64(e, 41)) + ((e & f) ^ (~e & g)) + _K512[t] + w[t]
            t2 = (_ror64(a, 28) ^ _ror64(a, 34) ^ _ror64(a, 39)) + ((a & b) ^ (a & c) ^ (b & c))
            h = g
            g = f
            f = e
            e = d + t1
            d = c
            c = b
            b = a
            a = t1 + t2
        s[0] += a
        s[1] += b
        s[2] += c
        s[3] += d
        s[4] += e
        s[5] += f
        s[6] += g
        s[7] += h

    def _words(self) -> bytes:
        out = bytearray()
        for i in range(self.digest_size // 8):
            x = self._h[i]
            _put32(out, u32(int(x >> 32)), True)
            _put32(out, u32(int(x & u64(0xFFFFFFFF))), True)
        return bytes(out)

    def copy(self) -> HASH:
        h = _SHA512(self.name, self.digest_size, self._h.copy())
        self._copy_into(h)
        return h

    def digest(self) -> bytes:
        return self._final(16, True)


def md5(data: bytes | bytearray = b"", *, usedforsecurity: bool = True) -> HASH:
    """Returns a md5 hash object; optionally initialized with a string."""
    h = _MD5()
    h.update(data)
    return h


def sha1(data: bytes | bytearray = b"", *, usedforsecurity: bool = True) -> HASH:
    """Returns a sha1 hash object; optionally initialized with a string."""
    h = _SHA1()
    h.update(data)
    return h


def sha224(data: bytes | bytearray = b"", *, usedforsecurity: bool = True) -> HASH:
    """Returns a sha224 hash object; optionally initialized with a string."""
    h = _SHA256("sha224", 28, [u32(0xc1059ed8), u32(0x367cd507), u32(0x3070dd17), u32(0xf70e5939), u32(0xffc00b31), u32(0x68581511), u32(0x64f98fa7), u32(0xbefa4fa4)])
    h.update(data)
    return h


def sha256(data: bytes | bytearray = b"", *, usedforsecurity: bool = True) -> HASH:
    """Returns a sha256 hash object; optionally initialized with a string."""
    h = _SHA256("sha256", 32, [u32(0x6a09e667), u32(0xbb67ae85), u32(0x3c6ef372), u32(0xa54ff53a), u32(0x510e527f), u32(0x9b05688c), u32(0x1f83d9ab), u32(0x5be0cd19)])
    h.update(data)
    return h


def sha384(data: bytes | bytearray = b"", *, usedforsecurity: bool = True) -> HASH:
    """Returns a sha384 hash object; optionally initialized with a string."""
    h = _SHA512("sha384", 48, [u64(0xcbbb9d5dc1059ed8), u64(0x629a292a367cd507), u64(0x9159015a3070dd17), u64(0x152fecd8f70e5939), u64(0x67332667ffc00b31), u64(0x8eb44a8768581511), u64(0xdb0c2e0d64f98fa7), u64(0x47b5481dbefa4fa4)])
    h.update(data)
    return h


def sha512(data: bytes | bytearray = b"", *, usedforsecurity: bool = True) -> HASH:
    """Returns a sha512 hash object; optionally initialized with a string."""
    h = _SHA512("sha512", 64, [u64(0x6a09e667f3bcc908), u64(0xbb67ae8584caa73b), u64(0x3c6ef372fe94f82b), u64(0xa54ff53a5f1d36f1), u64(0x510e527fade682d1), u64(0x9b05688c2b3e6c1f), u64(0x1f83d9abfb41bd6b), u64(0x5be0cd19137e2179)])
    h.update(data)
    return h


def _bytes(data: bytes | bytearray) -> bytes:
    return bytes(data) if isinstance(data, bytearray) else data


def new(name: str, data: bytes | bytearray = b"", *, usedforsecurity: bool = True) -> HASH:
    """new(name, data=b'') - Return a new hashing object using the named algorithm."""
    kind = name.lower()
    if kind == "md5":
        return md5(data)
    if kind == "sha1":
        return sha1(data)
    if kind == "sha224":
        return sha224(data)
    if kind == "sha256":
        return sha256(data)
    if kind == "sha384":
        return sha384(data)
    if kind == "sha512":
        return sha512(data)
    raise ValueError("unsupported hash type " + name)


def pbkdf2_hmac(hash_name: str, password: bytes | bytearray, salt: bytes | bytearray, iterations: int,
                dklen: int | None = None) -> bytes:
    """Password based key derivation function 2 (PKCS #5 v2.0) with HMAC as
    pseudorandom function."""
    inner = new(hash_name)
    outer = new(hash_name)
    size = inner.block_size
    key = _bytes(password)
    if len(key) > size:
        key = new(hash_name, key).digest()
    padded = key + bytes(size - len(key))
    inner.update(bytes([b ^ 0x36 for b in padded]))
    outer.update(bytes([b ^ 0x5C for b in padded]))
    if iterations < 1:
        raise ValueError("iteration value must be greater than 0.")
    length = inner.digest_size if dklen is None else dklen
    if length < 1:
        raise ValueError("key length must be greater than 0.")
    out = bytearray()
    block = 1
    while len(out) < length:
        h = inner.copy()
        h.update(_bytes(salt) + block.to_bytes(4, "big"))
        o = outer.copy()
        o.update(h.digest())
        u = o.digest()
        total = bytearray(u)
        for _ in range(iterations - 1):
            h = inner.copy()
            h.update(u)
            o = outer.copy()
            o.update(h.digest())
            u = o.digest()
            for i in range(len(total)):
                total[i] ^= u[i]
        out.extend(total)
        block += 1
    return bytes(out[:length])
