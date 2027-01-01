# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Names no class of ships.py, whose objects its functions take: their types are imported for the types alone."""


class Part:
    w = 0


def move(s, n):
    s.x += n
    p = heaviest(s)
    return p.w + s.x


def heaviest(s):
    best = None
    for p in s.parts:
        if best is None or p.w > best.w:
            best = p
    return best


def turn(s, n):
    s.x -= n
    return s


def both(ss):
    return [s.x for s in ss] + [Part().w]


def name(side, n):
    return side.name + str(side.value + n)
