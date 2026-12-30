"""struct.pack_into() of a mapped file writes the items before one that does not fit."""

import mmap
import struct

m = mmap.mmap(-1, 16)
m[:] = b"\xff" * 16
v = memoryview(m)
for n in [300, 5]:
    try:
        struct.pack_into("<HBH", v, 2, 7, n, 9)
    except struct.error as e:
        print(e)
    print(bytes(v))
b = bytearray(b"\xff" * 8)
try:
    struct.pack_into("<HBH", b, 1, 7, 300, 9)
except struct.error as e:
    print(e)
print(b)
v.release()
