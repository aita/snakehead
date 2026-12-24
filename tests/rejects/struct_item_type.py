# error: 4:25: struct: 'I' takes an int, not float
import struct

print(struct.pack("<I", 1.5))
