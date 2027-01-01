# SPDX-License-Identifier: MIT
# snakehead: mode=python
# math.floor, ceil and trunc of an Any that holds no number: a str is no number to them, as it is to float()
import math


class Half:
    def __init__(self, v):
        self.v = v

    def __float__(self):
        return self.v


class Index:
    def __index__(self):
        return 7


class Own:
    def __floor__(self):
        return "fl"

    def __ceil__(self):
        return "ce"

    def __trunc__(self):
        return "tr"


class Plain:
    pass


def show(f, v):
    try:
        print(f(v))
    except (TypeError, ValueError, OverflowError) as e:
        print(type(e).__name__, e)


def main():
    fs = [math.floor, math.ceil, math.trunc, lambda v: math.floor(v), lambda v: math.ceil(v), lambda v: math.trunc(v)]
    for v in (3.7, -3.7, 3, True, "3.7", "3", "x", b"3", bytearray(b"3"), None, [1], (1, 2), {}, 10**30, -0.5,
              float("inf"), float("nan"), Own(), Plain()):
        for f in fs:
            show(f, v)
    for v in (Half(2.5), Index()):
        for f in (fs[0], fs[1], fs[3], fs[4]):
            show(f, v)


main()
