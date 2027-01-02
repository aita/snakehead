# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Value classes in their boxes shared by threads: an attribute stored by all, a dict keyed by them
import threading

import tvm


class Box:
    def __init__(self):
        self.v = [tvm.mk][0](0)
        self.d = {}
        self.bad = 0


def work(b, k):
    fs = [tvm.mk, tvm.pt, tvm.add]
    for i in range(3000):
        b.v = fs[0](i + k)
        s = b.v
        if s.a + s.b != 2 * 10**20 or fs[2](s) != 2 * 10**20:
            b.bad += 1
        b.d[fs[1](i % 50)] = s
        if (i % 50, -(i % 50)) not in b.d:
            b.bad += 1


def main():
    b = Box()
    ts = [threading.Thread(target=work, args=(b, k)) for k in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(b.bad, len(b.d), sorted([k[0] for k in b.d])[:4], b.d[(3, -3)].a > 0)


main()
