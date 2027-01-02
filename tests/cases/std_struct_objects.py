# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What pack() and the offsets take from objects of the program (__index__, __float__, __bool__), offsets past 64
# bits, and a buffer that such a method resizes
import struct


class I:
    def __init__(self, v):
        self.v = v

    def __index__(self):
        return self.v


class F:
    def __float__(self):
        return 2.5


class B:
    def __bool__(self):
        return False


class Raises:
    def __index__(self):
        raise ValueError("no")


def t(f, *a, **k):
    try:
        print(f(*a, **k))
    except Exception as e:
        print(type(e).__name__, e)


def native(c, v):
    """1 where an int of a native size takes v: the size and the range are the machine's"""
    try:
        return len(struct.pack(c, v)) // struct.calcsize(c)
    except struct.error as e:
        raise struct.error(str(e).partition(" requires ")[0]) from None


def main():
    b = bytes(range(16))
    for off in (2**70, -2**70, 2**63, 2**63 - 1, -2**63, I(4), I(2**70), True, 1.0, "1", None, 16, -16, -17, 13):
        t(struct.unpack_from, "<i", b, off)
        t(struct.pack_into, "<i", bytearray(16), off, 7)
        t(struct.Struct("<i").unpack_from, b, offset=off)
    for c in "bBhHiIlLqQnN":
        for v in (I(5), I(-1), I(300), I(2**70), F(), Raises(), True, 1.0, "1", None):
            if c in "lLnN":   # (of another size on WebAssembly)
                t(native, c, v)
            else:
                t(struct.pack, c, v)
            if c not in "nN":
                t(struct.pack, ">" + c, v)
    for c in "efd":
        for v in (I(5), F(), I(2**2000), Raises(), True, 1, "1", None, 10**400):
            t(struct.pack, "<" + c, v)
    for v in (I(0), B(), F(), [], [0], "", "x", None, 0.0, Raises()):
        t(struct.pack, "?", v)
    for v in (I(65), 65, "a", b"ab", b"a", bytearray(b"a")):
        t(struct.pack, "c", v)
        t(struct.pack, "3s", v)
        t(struct.pack, "3p", v)


main()


class Grow:
    def __init__(self, b, grow):
        self.b = b
        self.grow = grow

    def __index__(self):
        if self.grow:
            self.b.extend(b"x" * 100)
        else:
            self.b.clear()
        return 1


def resized():
    for grow in (True, False):
        for n in range(3):
            b = bytearray(12)
            vals = [1, 2, 3]
            vals[n] = Grow(b, grow)
            try:
                struct.pack_into("<iii", b, 0, *vals)
            except BufferError as e:
                print("BufferError", e)


resized()


def made_again():
    s = struct.Struct(">h")
    s.__init__(">hh")
    for bad in ("$", "h\0", "\udc00"):
        try:
            s.__init__(bad)
        except (struct.error, UnicodeEncodeError) as e:
            print(type(e).__name__)
        print(s.format, s.size, s.pack(1, 2))


made_again()
