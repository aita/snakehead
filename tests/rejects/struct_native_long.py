# error: 4:21: struct: the size of 'l' in native mode is the target's, which a constant format cannot say yet: start the format with '<', '>' or '=' and write i or q (the format "l")
import struct

print(struct.unpack("l", b"12345678"))
