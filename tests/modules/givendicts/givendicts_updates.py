# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A set that one thread updates as a whole (intersection_update() and the others) while another adds to it, and a dict's repr
while others add and remove keys: nothing that stays is missing."""
import threading

import givendicts_typed as t

bad = []
BASE = [i * 100003 + 77 for i in range(50)]
KEEP = 400


def update(what, d, start):
    start.wait()
    every = set(BASE) | {10**8 + i * 7919 for i in range(KEEP)}
    try:
        for i in range(40):
            if what.endswith("two"):
                d.intersection_update(every, list(every))
            elif what.endswith("list"):
                d.intersection_update(iter(sorted(every)))
            elif what.endswith("set"):
                d &= every
            elif what.endswith("turn"):
                d.symmetric_difference_update([5 + i, 5 + i])
                d.symmetric_difference_update((3, 4))
                d.symmetric_difference_update((3, 4))
            else:
                d.difference_update([1, 2], {3}, "abc")
                d.update(range(3), [1])
    except Exception as e:
        bad.append("update: %s: %s" % (type(e).__name__, e))


def add(d, start):
    start.wait()
    try:
        for i in range(KEEP):
            d.add(10**8 + i * 7919)
    except Exception as e:
        bad.append("add: %s: %s" % (type(e).__name__, e))


def change(d, start):
    start.wait()
    for i in range(1500):
        d["k%d" % i] = i
        del d["k%d" % i]


def show(d, start):
    start.wait()
    for _ in range(150):
        s = repr(d)
        for x in BASE:
            if "'%d': %d" % (x, x) not in s:
                bad.append("repr: an entry is gone")


def main():
    for typed in (False, True):
        for what in ("two", "list", "set", "turn", "difference"):
            for turn in range(30):
                d = set(BASE)
                if typed:
                    t.add(d, BASE[0])
                start = threading.Event()
                threads = [threading.Thread(target=update, args=(what, d, start)), threading.Thread(target=add, args=(d, start))]
                for x in threads:
                    x.start()
                start.set()
                for x in threads:
                    x.join()
                gone = sum(1 for i in range(KEEP) if 10**8 + i * 7919 not in d) + sum(1 for x in BASE if x not in d)
                if gone:
                    bad.append("gone %d" % gone)
            print(typed, what, len(bad), sorted(set(bad))[:3])
            bad.clear()
    for how in ("dynamic", "strs", "ints"):
        for turn in range(10):
            d = {str(x): x for x in BASE}
            if how == "strs":
                t.fill(d, "a")
            elif how == "ints":
                t.put(d, "a")
            start = threading.Event()
            threads = [threading.Thread(target=change, args=(d, start)), threading.Thread(target=show, args=(d, start))]
            for x in threads:
                x.start()
            start.set()
            for x in threads:
                x.join()
        print("repr", how, len(bad), sorted(set(bad))[:3])
        bad.clear()


main()
