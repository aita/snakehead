# SPDX-License-Identifier: MIT
# An array.array as the buffer of unpack_from(), unpack() and pack_into(): its own bytes, items of several among them
import struct
from array import array

HEADER = struct.Struct("<4sHI")


def main() -> None:
    a = array("B", range(16))
    print(struct.unpack_from("<HI", a, 3), struct.unpack_from(">HI", a, -7), HEADER.unpack_from(a, 2))
    h = array("h", [1, -2, 300, 400])
    print(struct.unpack("<4h", h), struct.unpack_from("<i", h, 4), len(h))
    d = array("d", [1.5, 2.5])
    print(struct.unpack("<2d", d), struct.unpack_from("<d", d, 8))
    struct.pack_into("<d", d, 8, -0.25)
    struct.pack_into("<Hb", h, 1, 0xABCD, -1)
    struct.pack_into("5s", a, 2, b"xy")
    struct.pack_into("4p", a, -5, b"pqrst")
    struct.pack_into("<?ef", a, 8, True, 0.5, 1e10)
    print(a, h, d)
    empty = array("i")
    for f in (0, 1, 2, 3, 4, 5):
        try:
            if f == 0:
                print(struct.unpack("<i", empty))
            elif f == 1:
                struct.pack_into("<i", empty, 0, 1)
            elif f == 2:
                print(struct.unpack_from("<q", h, 1))
            elif f == 3:
                struct.pack_into("<q", h, -7, 1)
            elif f == 4:
                struct.pack_into("<H", a, 0, 70000)
            else:
                print(struct.unpack("<3h", h))
        except struct.error as e:
            print(e)
    pixels = array("I", [0]) * 4
    for i in range(4):
        struct.pack_into("<BBBB", pixels, i * 4, i, 2 * i, 3 * i, 255)
    print(pixels, struct.unpack("<16B", pixels))
    b = bytearray(6)
    struct.pack_into(">3sH", b, 1, b"abcdef", 513)
    print(b)


main()
