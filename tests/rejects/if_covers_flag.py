# error: 10:1: f can reach its end without returning a int
from enum import Flag


class Bits(Flag):
    A = 1
    B = 2


def f(c: Bits) -> int:
    if c == Bits.A:
        return 1
    elif c == Bits.B:
        return 2
