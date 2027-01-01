# SPDX-License-Identifier: MIT
# snakehead: mode=python
# struct with formats made when the program runs: bytes, a NUL, a character past ASCII
import struct


def into(f):
    b = bytearray(9)
    struct.pack_into(f, b, 1, 7)
    return b


def main():
    for f in (b"<i", "<i\0", "\0", "é", b"\xff", b"i\0", "=i2H", "y\0", b"", 3):
        for g in (struct.calcsize, struct.Struct, lambda f: struct.unpack(f, b"1234"), lambda f: struct.pack(f, 5), lambda f: struct.unpack_from(f, bytearray(b"12345678"), 1),
                  lambda f: list(struct.iter_unpack(f, b"12345678")), into, lambda f: struct.Struct(f).unpack(b"abcd")):
            try:
                print(repr(f), repr(g(f)))
            except (struct.error, UnicodeEncodeError) as e:
                print(repr(f), type(e).__name__, e)
            except TypeError:
                print(repr(f), "TypeError")


main()
