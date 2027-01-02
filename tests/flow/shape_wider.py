# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Generators, objects that iterate, operators' own methods, an exception that a clause names, bytearray, a parser and a copy: their
# types are followed (docs/design/flow-types.md, 9).
# holds: V x = float
# holds: V y = float
# holds: __add__ o = V
# holds: __mul__ k = float
# holds: odd x = int
# holds: main q = V
# holds: show e = !ValueError
# holds: main b = bytearray
# holds: main w = V
# holds: main n = int
import argparse
import copy


class V:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __add__(self, o):
        return V(self.x + o.x, self.y + o.y)

    def __mul__(self, k):
        return V(self.x * k, self.y * k)

    def __eq__(self, o):
        return self.x == o.x and self.y == o.y


def primes(n):
    k = 2
    while k < n:
        for d in range(2, k):
            if k % d == 0:
                break
        else:
            yield k
        k += 1


class Chain:
    def __init__(self, v, rest):
        self.v = v
        self.rest = rest

    def __iter__(self):
        c = self
        while c is not None:
            yield c.v
            c = c.rest


def odd(x):
    return x % 2


def show(e):
    return str(e) + "!"


def main():
    t = 0
    for p in primes(40):
        t += odd(p)
    v = V(1.0, 2.0)
    for q in Chain(v, Chain(v + v, None)):
        v = v + q * 2.0
    print(t, v.x, v.y, v == V(1.0, 2.0))
    try:
        raise ValueError("bad")
    except ValueError as e:
        print(show(e))
    b = bytearray(b"ab")
    b.append(99)
    print(bytes(b), sum(b))
    argparse.ArgumentParser(prog="p").parse_args([])
    w = copy.deepcopy(v)
    n = 0
    for c in b:
        n += c
    print(w == v, n)


main()
