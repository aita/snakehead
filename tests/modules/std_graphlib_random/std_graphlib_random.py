# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""graphlib on random graphs: the orders, the cycles found and the errors, with nodes that are equal and not the same."""
import graphlib
import random


def one(r, names):
    g = {}
    for n in names:
        if r.random() < .8:
            g[n] = [r.choice(names) if r.random() < .15 else names[int(r.random() * (names.index(n) + 1)) - 1] for _ in range(r.randrange(4))]
    return g


r = random.Random(5)
for k in range(400):
    g = one(r, [[0, 1, 2, 3, 4, 5, 6, 7], ["a", "b", "c", "d"], [(1, 2), 1.0, 1, True, "x", None]][k % 3])
    try:
        print(list(graphlib.TopologicalSorter(g).static_order()))
    except graphlib.CycleError as e:
        print(e.args)
    t = graphlib.TopologicalSorter(g)
    t.add(3, 2.0, 1)
    t.add(3.0, 2, 9)
    try:
        t.prepare()
    except graphlib.CycleError as e:
        print("cycle", e.args[1])
    while t.is_active():
        now = t.get_ready()
        print(now, end=" ")
        if len(now) == 0:
            break
        t.done(*now)
    for bad in (77, 3):
        try:
            t.done(bad)
        except ValueError as e:
            print(e)
