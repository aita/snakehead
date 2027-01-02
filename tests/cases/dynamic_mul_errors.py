# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A sequence times what is no int: the other's own __rmul__ or __mul__, else CPython's TypeError


class R:
    def __rmul__(self, o):
        return ("r", o)


class M:
    def __mul__(self, o):
        return ("m", o)


class S:
    pass


class Three:
    def __index__(self):
        return 3


def main():
    seqs = [(1,), [2], "ab", b"cd", bytearray(b"ef")]
    for x in [R(), M(), S(), Three(), 2, True, 2.0, None, (3,), [4], "x", b"y"]:
        for s in seqs:
            for f in (lambda: s * x, lambda: x * s):
                try:
                    print(f())
                except TypeError as e:
                    print(e)


main()
