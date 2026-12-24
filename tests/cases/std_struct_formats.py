# SPDX-License-Identifier: MIT
# struct with constant formats: unpack() gives a tuple of the types the format says, from a
# literal, a module variable assigned once or a struct.Struct of one.
import struct
from struct import Struct, pack, unpack_from
from typing import Any

HEADER = struct.Struct("<4sii")
FMT = "<" + "HB"


def anys(x: Any) -> str:
    if isinstance(x, bytes):
        return f"bytes {len(x)}"
    if isinstance(x, bytearray):
        return f"bytearray {len(x)}"
    return "other"


def main() -> None:
    data = struct.pack("<4sii", b"PWAD", 3, -12)
    print(data, len(data))
    magic, count, at = struct.unpack("<4sii", data)
    print(magic, count + 1, at)
    print(HEADER.unpack_from(data, 0), HEADER.size, HEADER.format)
    m, n, o = HEADER.unpack(data)
    print(m == b"PWAD", n, o)
    buf = bytearray(20)
    HEADER.pack_into(buf, 4, b"ab", 1, 2)
    print(buf)
    struct.pack_into("<h", buf, 0, -2)
    print(buf, struct.unpack_from("<h", buf))
    for a, b in struct.iter_unpack(FMT, bytes([1, 0, 2, 3, 0, 4])):
        print(a + b)
    print(unpack_from(">Hf", pack(">Hf", 7, 1.5)))
    (x,) = struct.unpack("?", b"\x02")
    print(x, struct.unpack("<d", struct.pack("<d", 3))[0] + 1)
    try:
        struct.unpack("<I", b"abc")
    except struct.error as e:
        print("error", e)
    try:
        pack("<B", 256)
    except struct.error as e:
        print("error", e)
    print(Struct("<q").pack(2**62), anys(b"ab"), anys(bytearray(3)), anys(1))


main()


def at_top() -> None:
    print(HEADER.unpack(b"WAD!12345678"), struct.unpack(FMT, b"abc"))


# at the module's top, and in a function the top calls (infer_roundtrip_test: without its hint too)
at_top()
PAIR = Struct(FMT)
print(PAIR.pack(1, 2), HEADER.unpack(b"WAD!12345678"))
for h, b in PAIR.iter_unpack(b"abcdef"):
    print(h, b)
