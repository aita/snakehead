"""Formats of struct that are known without being written in the call: a local's, one of two, an f-string's, a
field's; and methods with a format among their parameters, called in every way."""

# snakehead: mode=python
import struct

E1 = "<"
SIZE = 3


def local(d):
    fmt = "<hhi"
    a, b, c = struct.unpack(fmt, d)
    return a + b + c


def choice(d, big):
    fmt = "<hhi" if big else "<hhI"
    x = struct.unpack(fmt, d)
    return x[0], x[2]


def mixed(d, big):
    return struct.unpack("<if" if big else "<hhI", d)


def named(d):
    return struct.unpack(f"{E1}hhi", d)[1] + struct.unpack("%shhi" % E1, d)[0]


def counts(d, n):
    fmt = f"{E1}{n}H"
    return (
        sum(struct.unpack(fmt, d[: 2 * n])),
        struct.unpack("%s%dH" % (E1, n), d[: 2 * n]),
    )


def again(d, k):
    fmt = "<hhi"
    if k:
        fmt = "<ii"
    return struct.unpack(fmt, d)


class R:
    F = "<hhi"

    def go(self, d):
        return struct.unpack(self.F, d)


d = bytes(range(8))
print(
    local(d),
    choice(d, True),
    choice(d, False),
    mixed(d, True),
    mixed(d, False),
    named(d),
    counts(d, 3),
    again(d, 0),
    again(d, 1),
    R().go(d),
)


class Reader:
    HEAD = struct.Struct("<hh")

    def __init__(self, big):
        self.s = struct.Struct("<hhi")
        self.two = struct.Struct("<ii")
        self.at = 0
        if big:
            self.two = struct.Struct("<hhhh")

    def go(self, d):
        a, b, c = self.s.unpack(d)
        return a + b + c

    def go2(self, d):
        return self.two.unpack(d), self.HEAD.unpack_from(d)

    def next(self, d):
        x = self.s.unpack_from(d, self.at)
        self.at += self.s.size
        return x[2]


long = bytes(range(16))
r = Reader(False)
print(r.go(d), r.go2(d), Reader(True).go2(d), r.next(long), r.next(long))
try:
    r.next(long)
except struct.error as e:
    print(e)


class H:
    FMT = "<hhi"

    def f(self, d):
        return struct.unpack(self.FMT, d)

    @classmethod
    def g(cls, d):
        return struct.unpack(H.FMT, d)

    @staticmethod
    def h(d, fmt="<hhi"):
        return struct.unpack(fmt, d)

    def named(self, name):
        return getattr(self, name)


class K(H):
    def f2(self, d):
        return super().h(d, "<hhI"), super().f(d), super().named("FMT")


print(H().f(d), H.g(d), H.h(d), H.h(d, "<ii"), H().h(d, fmt="<q"))
print(K().f2(d), K().named("FMT"))
m = H().named
n = H.h
print(m("FMT"), n(d, "<bbhi"))
