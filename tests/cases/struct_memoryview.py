"""struct over a memoryview: read and written in place, a part and a cast view too."""
import struct
from collections.abc import Callable

PAIR = struct.Struct("<IH")


def error(what: str, f: Callable[[], object]) -> None:
    try:
        f()
        print(what, "raised nothing")
    except (TypeError, ValueError, IndexError, struct.error) as e:
        print(what, type(e).__name__, e)


def put(v: memoryview, at: int, x: int) -> int:
    struct.pack_into("<I", v, at, x)
    return 0


def put_two(v: memoryview, x: int, y: int) -> int:
    struct.pack_into("<BB", v, 0, x, y)
    return 0


def reads(v: memoryview) -> None:
    print(struct.unpack_from("<IH", v, 2), struct.unpack_from("<I", v[4:]), struct.unpack_from("<I", v, -4), PAIR.unpack_from(v, 3))
    print(struct.unpack("<I", v[:4]), PAIR.unpack(v[1:7]), struct.unpack_from("<I", v.cast("I"), 4), struct.unpack_from(">hdB", v, 5)[0])
    print(struct.unpack_from("4s3p?", v[2:], 1))
    for at in (17, -21, -2, 2**40):
        error("read", lambda: struct.unpack_from("<I", v, at)[0])
    error("size", lambda: struct.unpack("<I", v[:5])[0])
    total = 0
    for i in range(0, len(v), 4):
        a, b = struct.unpack_from("<HH", v, i)
        total += a * b
    print(total)


def writes(a: bytearray) -> None:
    v = memoryview(a)
    struct.pack_into("<IB", v, 1, 0x11223344, 255)
    print(a.hex())
    struct.pack_into("<I", v[4:], 0, 7)
    PAIR.pack_into(v[10:], 2, 2**32 - 1, 513)
    struct.pack_into(">d", v.cast("I"), 12, 1.5)
    struct.pack_into("4sx", v, 0, b"ab")
    print(a.hex())
    for at in (18, -3, -30):
        error("write", lambda: put(v, at, 1))
    error("value", lambda: put_two(v, 9, 300))
    print(a.hex())
    error("large", lambda: put(v[8:], 0, 2**32))
    error("read only", lambda: put(v.toreadonly(), 0, 1))
    error("of a bytes", lambda: put(memoryview(b"abcdef"), 0, 1))
    part = v[3:]
    v.release()
    error("released", lambda: struct.unpack_from("<I", v)[0])
    error("released", lambda: put(v, 0, 1))
    put(part, 1, 5)
    print(a.hex())


def main() -> None:
    a = bytearray(range(20))
    reads(memoryview(a))
    reads(memoryview(bytes(a)))
    reads(memoryview(b"xx" + bytes(a))[2:])
    writes(a)


main()
