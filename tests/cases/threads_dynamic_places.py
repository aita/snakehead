# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Threads that share places of the program and meet objects of other classes there: a place never pairs one class with what
# it learnt of another
import threading


class A:
    def __init__(self, n):
        self.pad = None
        self.n = n
        self.k = n + 1

    def step(self, d):
        return self.n + d

    def __add__(self, o):
        return self.n + 1

    def __len__(self):
        return 1


class B:
    def __init__(self, n):
        self.k = n + 2
        self.n = n

    def step(self, d):
        return self.n + 2 * d

    def __add__(self, o):
        return self.n + 2

    def __len__(self):
        return 2


class C:
    k = 7

    def __init__(self, n):
        self.one = 1
        self.two = 2
        self.three = 3
        self.n = n

    def step(self, d):
        return self.n + 3 * d

    def __add__(self, o):
        return self.n + 3

    def __len__(self):
        return 3


def visit(o):
    o.n = 5
    return o.n + o.k + o.step(10) + (o + o) + len(o)


def work(make, out, at):
    total = 0
    for i in range(4000):
        total += visit(make(5))
    out[at] = total


def main():
    makers = [A, B, C, A, B, C]
    out = [0] * len(makers)
    threads = [threading.Thread(target=work, args=(m, out, i)) for i, m in enumerate(makers)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(out)


main()
