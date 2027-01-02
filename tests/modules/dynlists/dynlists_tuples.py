# SPDX-License-Identifier: MIT
# snakehead: mode=python
# As dynlists.py, of the lists that a tuple holds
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
    change("a tuple's item", h, lambda: h.tt[0].append(4), 4)
    change("a result's tuple's item", h, lambda: h.t()[0].append(4), 4)
    change("a list of tuples' item", h, lambda: h.tups()[0][1].append(4), 4)


main()
