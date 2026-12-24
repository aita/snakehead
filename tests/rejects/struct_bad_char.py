# error: 4:21: struct: bad char in struct format (the format "<y")
import struct

print(struct.unpack("<y", b""))
