# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What dynamic code changes in a typed list is there for typed code, or the change is a TypeError: a change that
# only a copy gets would be lost
import tl


def change(name, h, f, by):
    before = h.total()
    try:
        f()
    except TypeError:
        by = 0
    print(name, h.total() - before == by)


def main():
    h = [tl.H()][0]
    change("bytes field", h, lambda: h.bs.append(b"xyz"), 3)
    change("bytearray field", h, lambda: h.ba.append(bytearray(b"12")), 2)
    change("int field", h, lambda: h.xs.append(5), 5)
    change("a list's item", h, lambda: h.nn[0].append(4), 4)
    change("a result's item", h, lambda: h.rows()[0].append(9), 9)
    change("a function's result's item", h, lambda: [tl.rows][0](h)[0].append(9), 9)
    change("an optional result's item", h, lambda: h.opt()[0].append(4), 4)
    took = 0
    for good in (b"1", b"23"):
        h.bs = [good]
        took += len(h.bs[0])
    print(took, h.total() > 0, h.bs)
    try:
        h.bs = [b"1", 2]
        print("a list of other things")
    except TypeError:
        print("a list of other things")
    h.bs = [b"1"]
    print(h.pairs(), h.bflat())

main()
