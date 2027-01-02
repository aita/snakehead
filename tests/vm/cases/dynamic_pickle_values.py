# SPDX-License-Identifier: MIT
# snakehead: mode=python
# pickle of the built-in types: the bytes of each protocol, which are those of the C pickler, and what is read back
import binascii
import pickle


def values():
    s = "".join(["a", "bc"])
    t = "".join(["a", "bc"])
    shared = [1, 2]
    cyc = []
    cyc.append(cyc)
    d = {"x": 1}
    d["self"] = d
    lt = []
    tup = (1, lt)
    lt.append(tup)
    lt4 = []
    tup4 = (1, 2, 3, lt4)
    lt4.append(tup4)
    yield "none", [None, True, False]
    yield "ints", [0, 1, 255, 256, 65535, 65536, -1, -128, -129, 2**31 - 1, 2**31, -2**31, -2**31 - 1, 2**63, -2**63, 2**70, -2**71, 2**2050, -2**2047]
    yield "floats", [0.0, -0.0, 1.5, 1e300, float("inf"), float("-inf"), 1e-320]
    yield "strs", [s, t, s, "", "é", "日本", "\U0001f600", "a\nb\\c\0\r\x1a", "x" * 255, "y" * 256, "\ud800"]
    yield "bytes", [b"", b"abc", b"\xff\x00", b"x" * 256]
    yield "bytearray", [bytearray(), bytearray(b"abc")]
    yield "tuples", [(), (1,), (1, 2), (1, 2, 3), (1, 2, 3, 4), ((), ((),))]
    yield "lists", [[], [1], [[1], [2, [3]]], shared, shared]
    yield "dicts", [{}, {1: 2}, {"a": [1], "b": {"c": None}}, {(1, 2): 3, None: 4, 1.5: 5, True: 6}]
    yield "sets", [set(), {1, 2, 3}, frozenset(), frozenset({3, 4}), {"a"}, {(1, 2)}]
    yield "ranges", [range(3), range(1, 10, 2)]
    yield "types", [int, str, list, dict, bytes, type(None), type, range, int, NotImplemented]
    yield "cycles", [cyc, d, tup, lt, tup4, lt4]


def main():
    for name, x in values():
        for p in range(6):
            b = pickle.dumps(x, p)
            print(name, p, len(b), binascii.crc32(b))
            if len(b) < 200:
                print(b)
            y = pickle.loads(b)
            if name != "cycles":
                print(y == x, type(y) is type(x))
            else:
                print(y[0][0] is y[0], y[1]["self"] is y[1], y[2][1][0] is y[2], y[2] is y[3][0], y[4] is y[5][0])


main()
