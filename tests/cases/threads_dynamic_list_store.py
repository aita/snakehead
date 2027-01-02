# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Four threads store objects into the items of one list of no known type, each into its own places, while all
of them read its length: every store is there at the end, and the collector saw each object."""
import threading


class Cell:
    def __init__(self, n):
        self.n = n
        self.pad = [n, n]


def work(xs, k, rounds):
    for r in range(rounds):
        for i in range(len(xs)):
            if i % 4 == k:
                xs[i] = Cell(r)


def main():
    xs = [None] * 64
    ts = [threading.Thread(target=work, args=(xs, k, 300)) for k in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(sum(c.n for c in xs), sum(len(c.pad) for c in xs), len(xs))


main()
