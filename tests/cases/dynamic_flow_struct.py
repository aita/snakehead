# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""The formats of struct: what unpack(), unpack_from() and iter_unpack() give is known where the format is (Flow.format_items)."""
import struct
from struct import unpack_from, Struct
HEAD = Struct("<ihf4s")
FMT = "<hh"
data = struct.pack("<ihf4s", 1, 2, 1.5, b"abcd")
def head(b):
    a, c, f, s = HEAD.unpack(b)
    return a + c, f, s
def by(fmt, b):
    return struct.unpack_from(fmt, b, 0)
class R:
    def __init__(self, b):
        self.s = Struct("<ii")
        self.b = b
        self.x, self.y = self.s.unpack(b)
    def rows(self):
        out = []
        for p, q in struct.iter_unpack(FMT, self.b):
            out.append(p * q)
        return out
r = R(struct.pack("<ii", 7, 8))
print(r.x + r.y, r.rows(), head(data), by("<ih", data), by("<f", data))
mixed = [1, "a", None]
for m in mixed:
    print(m)
try:
    struct.unpack("<i", b"")
except struct.error as e:
    print(e)
