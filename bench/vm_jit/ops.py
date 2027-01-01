# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dynamic code whose time is in small objects and in what classes define: digits by a constant, lists of nodes, tuples returned, operators'
methods, objects that are called, powers of floats. Each part's seconds go to stderr as `part NAME: S s`, its result to stdout."""
import sys
import time


def digits(n):
    t = 0
    for i in range(n):
        x = i * 7919
        while x > 0:
            t += x % 10
            x = x // 10
    return t


class Node:
    def __init__(self, v, nxt):
        self.v = v
        self.nxt = nxt


def chain(n):
    t = 0
    for i in range(n):
        head = None
        for k in range(10):
            head = Node(k, head)
        while head is not None:
            t += head.v
            head = head.nxt
    return t


def halves(n):
    return n // 2, n - n // 2


def tuples(n):
    t = 0
    for i in range(n):
        a, b = halves(i)
        t += a * 2 - b
    return t


class Vec:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __add__(self, o):
        return Vec(self.x + o.x, self.y + o.y)

    def __call__(self, k):
        return self.x + k


def operators(n):
    a = Vec(1, 2)
    b = Vec(1, 1)
    for i in range(n):
        a = a + b
    return a.x


def called_objects(n):
    f = Vec(1, 2)
    t = 0
    for i in range(n):
        t += f(i)
    return t


def powers(n):
    t = 0
    x = 0.5
    for i in range(n):
        t += (x - i) ** 2
    return t


def main():
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    for f, n in ((digits, 100000), (chain, 40000), (tuples, 500000), (operators, 200000), (called_objects, 500000), (powers, 500000)):
        t0 = time.perf_counter()
        print(f(n * k))
        print(f"part {f.__name__}: {time.perf_counter() - t0:.4f} s", file=sys.stderr)


main()
