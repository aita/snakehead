# mypy: disable-error-code="call-overload"
"""Offsets near the largest int, and items as wide as an int, whatever its size."""
import struct


def tried(b: bytes, o: int) -> None:
    try:
        print(struct.unpack_from("<I", b, o))
    except struct.error as e:
        print("struct.error", str(e)[:30])
    print(int.from_bytes(b[o : o + 1], "little"), int.from_bytes(b[o - 1 : o + 1], "little"))
    try:
        struct.pack_into("<H", bytearray(b), o, 1)
        print("packed")
    except struct.error as e:
        print("struct.error", str(e)[:30])


def main() -> None:
    for o in (2147483646, 2147483645, 2147483640, 1 << 30):
        for b in (b"", b"abc", bytes(8)):
            tried(b, o)
    data = bytearray(16)
    for code in "bhilqBHILQ":
        v = memoryview(data).cast(code)
        v[0] = 5
        v[1] = 100
        if code in "bhilq":
            v[1] = -7
        print(code, v[0], v[1])
        try:
            v[0] = 300 if code in "bB" else -40000 if code == "h" else 70000 if code == "H" else -1 if code in "ILQ" else 6
            print(v[0])
        except ValueError as e:
            print(e)


main()
