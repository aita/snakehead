# error: 4:7: pack expected 2 items for packing (got 1): CPython raises struct.error
import struct

print(struct.pack("<II", 1))
