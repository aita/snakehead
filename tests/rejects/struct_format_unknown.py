# error: 6:25: struct: the format is not a constant here, so the types it holds are not known: write it in the call, or as a module variable assigned once (HEADER = struct.Struct("<4sI")); dynamic code takes any format
import struct


def f(fmt: str, b: bytes) -> None:
    print(struct.unpack(fmt, b))
