# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A bytearray or an array given to a method of the library's that takes bytes, where the object's type is not known."""
import hashlib
import zlib
from array import array


class Other:
    def __init__(self):
        self.got = []

    def compress(self, data):
        self.got.append(data)
        return data

    def update(self, data):
        self.got.append(data)


def strict(b: bytes):
    return len(b)


def fed(o, data):
    return len(o.compress(data))


for d in (b"abc" * 40, bytearray(b"abc" * 40), array("B", [1, 2, 3, 4] * 9)):
    for o in (zlib.compressobj(), Other()):
        n = fed(o, d)
        print(type(o).__name__ == "Other", n > 0)
    for h in (hashlib.sha256(), hashlib.md5(), Other()):
        h.update(d)
        print(h.hexdigest() if hasattr(h, "hexdigest") else type(h.got[0]).__name__)
    c = zlib.compressobj()
    whole = c.compress(d) + c.flush()
    for x in (zlib.decompressobj(), zlib.decompressobj()):
        print(x.decompress(bytearray(whole)) == bytes(d), x.eof)
held = bytearray(b"first")
for f in (zlib.crc32, zlib.adler32, len):
    print(f(held))
for o in (zlib.compressobj(), hashlib.sha256()):
    for bad in ("text", 5, None, [1]):
        try:
            o.compress(bad) if hasattr(o, "compress") else o.update(bad)
        except TypeError as e:
            print(type(e).__name__)
print(strict(b"ab"))
