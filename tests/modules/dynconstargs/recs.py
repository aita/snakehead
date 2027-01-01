"""Functions that give a parameter to struct as the format, or to getattr() as the name."""

# snakehead: mode=python
import struct

PAIR = "<hh"


def rows(data, fmt, size):
    out = []
    for at in range(0, len(data), size):
        out.append(struct.unpack_from(fmt, data, at))
    return out


def first(data, fmt=PAIR):
    return struct.unpack_from(fmt, data)[0]


def down(data, fmt, n):
    """Calls itself: the copy calls the copy."""
    if n == 0:
        return 0
    return struct.unpack_from(fmt, data, n)[0] + down(data, fmt, n - 1)


def field(o, name):
    return getattr(o, name)


class Reader:
    def __init__(self, data):
        self.data = data
        self.at = 0

    def take(self, fmt):
        got = struct.unpack_from(fmt, self.data, self.at)
        self.at += struct.calcsize(fmt)
        return got

    def number(self, fmt):
        return self.take(fmt)[0]


class Other:
    def __init__(self):
        self.x = 3
        self.name = "o"

    def peek(self, fmt):
        return struct.unpack_from(fmt, b"\x01\x02\x03\x04")
