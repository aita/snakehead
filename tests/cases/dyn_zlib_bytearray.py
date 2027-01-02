# SPDX-License-Identifier: MIT
# snakehead: mode=python
import struct
import zlib
import zlib as z
from zlib import crc32


class Png:
    def __init__(self):
        self.buf = bytearray()
        self.parts = {"a": bytearray(b"xyz")}

    def chunk(self, tag, data):
        body = bytearray(tag)
        body += data
        self.buf += struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)
        return zlib.crc32(self.parts["a"]), zlib.crc32(self.buf), z.crc32(self.buf, 3), crc32(self.buf)



p = Png()
print(p.chunk(b"IHDR", b"123"), p.chunk(b"IDAT", bytearray(b"123")), p.buf)
print([zlib.crc32(v) for v in (b"a", bytearray(b"a"))])
c = 0
for v in [bytearray(b"a"), b"b"]:
    c = zlib.crc32(v, c)
print(c)
print(zlib.crc32(*[bytearray(b"a")]))


def bad(x):
    try:
        print(zlib.crc32(x))
    except TypeError as e:
        print(e)


for x in (3, "a", [1], None):
    bad(x)
co = zlib.compressobj()
packed = co.compress(p.buf) + co.flush()
print(zlib.decompress(bytearray(packed)) == p.buf, zlib.adler32(p.buf))
