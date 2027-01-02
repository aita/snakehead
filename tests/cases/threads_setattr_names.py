# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Fields of an object set and read by names computed when they run, from several threads."""

from threading import Thread


class Cell:
    def __init__(self):
        self.a = 0
        self.b = "s"


def write(c, names, values, n):
    for i in range(n):
        setattr(c, names[i % len(names)], values[i % len(values)])


def read(c, names, n, out):
    seen = 0
    for i in range(n):
        v = getattr(c, names[i % len(names)])
        if isinstance(v, list):
            seen += len(v)
        elif isinstance(v, str):
            seen += len(v)
    out.append(seen >= 0)


def main():
    c = Cell()
    names = ["".join(["", "a"]), "".join(["", "b"])]
    out = []
    ts = [
        Thread(target=write, args=(c, names, [1, [1, 2], "xyz"], 20000)),
        Thread(target=write, args=(c, names, [[3], 2.5, 10**30], 20000)),
        Thread(target=read, args=(c, names, 20000, out)),
        Thread(target=read, args=(c, names, 20000, out)),
    ]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(out)


main()
