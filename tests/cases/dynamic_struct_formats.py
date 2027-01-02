"""struct with formats known when compiling, and with counts alone computed, in dynamic code: what unpack()
gives has the types that the format says."""

# snakehead: mode=python
import struct

HEAD = struct.Struct("<4sHH")
FMT = "<hh"


def head(data):
    name, a, b = HEAD.unpack_from(data, 0)
    return name, a + b


def pairs(data, n):
    out = []
    for i in range(n):
        x, y = struct.unpack_from(FMT, data, 8 + i * 4)
        out.append((x, y))
    return out


def many(data, n):
    xs = struct.unpack("<%dH" % n, data[: 2 * n])
    ys = struct.unpack(f"<{n}H", data[: 2 * n])
    return xs, sum(ys)


def each(data):
    return [a * b for a, b in struct.iter_unpack("<BB", data)]


data = struct.pack("<4sHHhhhh", b"abcd", 1, 2, -3, 4, 5, -6)
print(head(data), pairs(data, 2), many(data, 3), each(data))
for n in (3, -1):
    try:
        print(many(data, n))
    except struct.error as e:
        print(e)


def loose(data, off):
    f, flag = struct.unpack_from("<f?", data, off)
    return f, flag


for d in (data, bytearray(data)):
    print(
        loose(d, 3),
        struct.unpack_from("<H", d, offset=4),
        struct.unpack_from("<H", buffer=d),
    )
for bad in (
    lambda: struct.unpack("<HH", b"abc"),
    lambda: struct.unpack_from("<H", data, 100),
    lambda: struct.unpack("<%dH" % 3, data),
    lambda: struct.unpack("<Hy", data),
):
    try:
        print(bad())
    except struct.error as e:
        print(type(e).__name__, e)


def join(points, lines):
    return b"".join(struct.pack("<hh", *p) for p in points) + b"".join(
        [struct.pack("<HH", *l) for l in lines]
    )


def packed(xs):
    return struct.pack("<%dh" % len(xs), *xs)


print(join([(1, 2), (3, -4)], [[1, 2], [3, 4]]), packed([1, 2, 3]), packed((5, 6)))
try:
    print(join([(1, 2, 3)], []))
except struct.error as e:
    print(e)
