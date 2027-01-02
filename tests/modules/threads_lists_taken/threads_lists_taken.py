# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists of python mode that several threads change while one of them gives them to typed code: nothing that goes in is lost,
whatever the list is at that moment (docs/design/list-item-types.md)."""

import json
import threading

import lib

ROUNDS = 40
EACH = 200


def together(*work):
    """Each of `work` in a thread of its own, all from one moment on."""
    start = threading.Barrier(len(work))
    wrong = []

    def run(f):
        start.wait()
        try:
            f()
        except Exception as e:
            wrong.append(type(e).__name__ + ": " + str(e))

    all = [threading.Thread(target=run, args=(f,)) for f in work]
    for t in all:
        t.start()
    for t in all:
        t.join()
    return wrong


def made(text="[]"):
    """A list whose items nothing but the run says: one that the compiler knows to hold ints is a typed list from the start, which no
    conversion meets."""
    return json.loads(text)


def append_all(xs, first):
    for i in range(EACH):
        xs.append(first + i)


def kept():
    """The list is taken, for good, while two threads append."""
    bad = 0
    for _ in range(ROUNDS):
        xs = made()
        held = []
        wrong = together(lambda: append_all(xs, 0), lambda: append_all(xs, 1000), lambda: held.append(lib.Stack(xs)))
        held[0].push(-1)
        if wrong or len(xs) != 2 * EACH + 1 or sorted(xs) != [-1] + list(range(EACH)) + list(range(1000, 1000 + EACH)) or xs is not held[0].items:
            bad += 1
    print("kept", bad)


def lent():
    """It is given for a call, again and again, while others append, and typed code appends and sorts."""
    bad = 0
    for _ in range(ROUNDS):
        xs = made()

        def typed():
            for i in range(50):
                lib.add(xs, -i)
                lib.sort_it(xs)
                lib.total(xs)

        wrong = together(lambda: append_all(xs, 0), lambda: append_all(xs, 1000), typed)
        if wrong or len(xs) != 2 * EACH + 50 or sum(xs) != sum(range(EACH)) + sum(range(1000, 1000 + EACH)) - sum(range(50)):
            bad += 1
    print("lent", bad)


def until_taken(xs, x):
    """x goes in when no typed code has the list: meanwhile it is a TypeError, and CPython has none"""
    while True:
        try:
            return xs.append(x)
        except TypeError:
            pass


def mixed():
    """Values of two types, so that the list is one of ints now and again, and one of any values."""
    bad = 0
    for _ in range(ROUNDS):
        xs = made()

        def strs():
            for i in range(EACH):
                until_taken(xs, "s" + str(i))

        def typed():
            for i in range(100):
                try:
                    lib.add(xs, -1)
                except TypeError:
                    until_taken(xs, -1)

        wrong = together(lambda: [until_taken(xs, i) for i in range(EACH)], strs, typed)
        ints = [x for x in xs if isinstance(x, int)]
        if wrong or len(ints) != EACH + 100 or sum(ints) != sum(range(EACH)) - 100 or len(xs) != 2 * EACH + 100:
            bad += 1
    print("mixed", bad)


def taken_out():
    """Each value is popped once."""
    bad = 0
    for _ in range(ROUNDS):
        xs = made(str(list(range(2 * EACH))))
        out = [[], []]

        def pops(mine):
            while True:
                try:
                    mine.append(xs.pop())
                except IndexError:
                    return

        wrong = together(lambda: pops(out[0]), lambda: pops(out[1]), lambda: [lib.total(xs) and lib.sort_it(xs) for _ in range(20)])
        if wrong or sorted(out[0] + out[1]) != list(range(2 * EACH)):
            bad += 1
    print("taken out", bad)


def changed_whole():
    """reverse(), remove(), insert() and a slice, which change more than one place, beside appends."""
    bad = 0
    for _ in range(ROUNDS):
        xs = made(str(list(range(5000, 5100))))
        held = []

        def whole():
            for i in range(50):
                xs.reverse()
                xs.remove(5000 + i)
                xs.insert(0, 7)
                xs[0:1] = [8, 9]
                xs.sort()

        wrong = together(lambda: append_all(xs, 0), whole, lambda: held.append(lib.Stack(xs)))
        if wrong or len(xs) != EACH + 100 - 50 + 100 or sum(xs) != sum(range(EACH)) + sum(range(5050, 5100)) + 50 * 17:
            bad += 1
    print("changed whole", bad)


def read():
    """What reads the whole list sees it whole: n values that were appended in their order."""
    bad = 0
    for _ in range(ROUNDS):
        xs = made()
        held = []
        seen = []

        def reads():
            for _ in range(100):
                n = len(xs)
                ys = xs[:]
                zs = [x for x in xs]
                seen.append(n <= len(ys) <= len(zs) and ys == list(range(len(ys))) and zs == list(range(len(zs))))

        wrong = together(lambda: append_all(xs, 0), reads, lambda: held.append(lib.Stack(xs)))
        if wrong or not all(seen) or held[0].items != list(range(EACH)):
            bad += 1
    print("read", bad)


def main():
    for f in [kept, lent, mixed, taken_out, changed_whole, read]:
        f()


main()
