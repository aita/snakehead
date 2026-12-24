# error: 7:11: struct: the format is not a constant here, so the types it holds are not known: write it in the call, or as a module variable assigned once (HEADER = struct.Struct("<4sI")); dynamic code takes any format
import struct


def f(b: bytes) -> None:
    s = struct.Struct("<I")
    print(s.unpack(b))
