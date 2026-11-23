# error: 10:12: unsupported operand types Perm and int
from enum import Flag


class Perm(Flag):
    R = 1


def f(p: Perm) -> Perm:
    return p | 2
