# SPDX-License-Identifier: MIT
# snakehead: mode=python
# pickle of containers of about a thousand items, which are written in batches, and of what fills the frames of protocol 4
import binascii
import pickle


def values():
    big = b"x" * 70000
    yield "large bytes", [b"a", big, big, "z" * 70000, "é" * 40000, bytearray(big)]
    # a batch is of 1000 entries
    for n in (999, 1000, 1001, 2001):
        yield "list%d" % n, list(range(n))
        yield "dict%d" % n, {i: str(i) for i in range(n)}
        yield "set%d" % n, set(range(n))
        yield "frozenset%d" % n, frozenset(range(n))
        yield "tuple%d" % n, tuple(range(n))
    yield "frames", [str(i) * 300 for i in range(200)]
    yield "many", [[i, str(i), {"k": i}] for i in range(300)]


def main():
    for name, x in values():
        for p in range(6):
            b = pickle.dumps(x, p)
            y = pickle.loads(b)
            print(name, p, len(b), binascii.crc32(b), y == x, type(y) is type(x))


main()
