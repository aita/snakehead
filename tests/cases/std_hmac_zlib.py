# hmac and zlib's checksums, against CPython.
import hmac
import zlib


def data(n: int) -> bytes:
    return bytes([(i * 73 + 11) % 256 for i in range(n)])


for name in ["md5", "sha1", "sha256", "sha384", "sha512"]:
    for keylen in [0, 1, 64, 65, 128, 129, 200]:
        h = hmac.new(data(keylen), data(100), name)
        print(h.name, h.digest_size, h.block_size, h.hexdigest())
    h = hmac.new(b"key", digestmod=name)
    h.update(b"The quick brown fox ")
    c = h.copy()
    h.update(bytearray(b"jumps over the lazy dog"))
    print(h.hexdigest(), c.hexdigest(), hmac.digest(b"key", b"message", name).hex())
print(hmac.compare_digest(b"abc", b"abc"), hmac.compare_digest(b"abc", b"abd"), hmac.compare_digest("abc", "abc"),
      hmac.compare_digest("a", "aa"), hmac.compare_digest(b"", b""))
for text in ["é"]:
    try:
        print(hmac.compare_digest(text, text))
    except TypeError as e:
        print(e)
for n in [0, 1, 5, 5551, 5552, 5553, 20000]:
    d = data(n)
    print(n, zlib.crc32(d), zlib.adler32(d), zlib.crc32(d, 12345), zlib.adler32(d, 0xFFF0FFF0), zlib.crc32(bytearray(d)))
print(zlib.adler32(b"Wikipedia"), zlib.crc32(b"The quick brown fox jumps over the lazy dog"))
