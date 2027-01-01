# SPDX-License-Identifier: MIT
# snakehead: mode=python
# bytes and bytearray with objects: __radd__ and __rmul__, __index__ as a count, a byte or a bound (one
# that changes the bytearray too), pairs of bytes for a dict, sum(), fromhex() of an instance
class R:
    def __radd__(self, o):
        return ("radd", o)

    def __rmul__(self, o):
        return ("rmul", o)

    def __rmod__(self, o):
        return ("rmod", o)

    def __lt__(self, o):
        return True

    def __gt__(self, o):
        return True


class Ix:
    def __init__(self, n):
        self.n = n

    def __index__(self):
        return self.n


class Sh:
    def __init__(self, b, n):
        self.b = b
        self.n = n

    def __index__(self):
        self.b.clear()
        return self.n


def t(f):
    try:
        print(f())
    except Exception as e:
        print(type(e).__name__, e)


def iadd(x, y):
    x += y
    return x


def imul(x, y):
    x *= y
    return x


def main():
    for x in (b"ab", bytearray(b"ab"), "ab", [1], (1,)):
        print(type(x).__name__)
        t(lambda: x + R())
        t(lambda: iadd(x, R()))
        t(lambda: x * R())
        t(lambda: imul(x, R()))
        t(lambda: x < R())
        t(lambda: x * Ix(2))
        t(lambda: Ix(2) * x)
        t(lambda: imul(x, Ix(2)))
        t(lambda: x * Ix(-1))
        t(lambda: x[Ix(0)])
    for x in (b"ab", bytearray(b"ab")):
        t(lambda: Ix(97) in x)
        t(lambda: Ix(1000) in x)
        t(lambda: R() in x)
        t(lambda: x.fromhex("6162"))
        t(lambda: dict([b"kv", b"ab"]))
        t(lambda: dict([bytearray(b"kv")]))
    t(lambda: dict(["kv"]))
    t(lambda: dict([b"kvx"]))
    t(lambda: dict([3]))
    t(lambda: sum([b"a", b"b"], b""))
    t(lambda: sum([bytearray(b"a")], bytearray()))
    t(lambda: sum([b"a", b"b"]))
    t(lambda: sum(["a"], ""))
    b = bytearray(b"abcabc")
    t(lambda: b.find(b"c", Sh(b, 0)))
    b = bytearray(b"abcabc")
    t(lambda: b.count(b"c", 0, Sh(b, 6)))
    b = bytearray(b"abcabc")
    t(lambda: b.startswith(b"abc", Sh(b, 0)))
    b = bytearray(b"abcabc")
    t(lambda: b.split(b"c", Sh(b, 3)))
    b = bytearray(b"abcabc")
    t(lambda: b.replace(b"c", b"d", Sh(b, 3)))
    b = bytearray(b"abcabc")
    t(lambda: b.center(Sh(b, 10)))
    b = bytearray(b"abcabc")
    t(lambda: b.zfill(Sh(b, 10)))
    b = bytearray(b"ab\tcabc")
    t(lambda: b.expandtabs(Sh(b, 4)))
    b = bytearray(b"abcabc")
    t(lambda: b.hex(":", Sh(b, 2)))
    b = bytearray(b"abcabc")
    t(lambda: b[Sh(b, 0):])
    b = bytearray(b"abcabc")
    t(lambda: b[Sh(b, 0)])


main()
