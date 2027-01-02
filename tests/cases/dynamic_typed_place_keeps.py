# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An object of dynamic code handed to a typed place, an annotated parameter, field or local, is read as
# its class there and is the same object: what keeps it keeps it past the function that made it.
from dataclasses import dataclass


class N:
    def __init__(self, n):
        self.n = n


KEPT = []


def keep(o: N) -> int:
    KEPT.append(o)
    return 1


@dataclass
class Box:
    o: N

    def __post_init__(self):
        KEPT.append(self.o)


def handed(k):
    b = N(k + 1)
    return keep(b)


def boxed(k):
    b = N(k + 20)
    return Box(b).o.n


def back(k):
    b = N(k + 50)
    c: N = b
    return c


def fill(k):
    a: N = N(k * 7)
    b: N = N(k * 11)
    return a.n + b.n


def main():
    got = []
    total = 0
    for i in range(4):
        total += handed(i) + boxed(i)
        got.append(back(i))
        total += fill(i + 100)
    print(total, [o.n for o in KEPT], [o.n for o in got])


main()
