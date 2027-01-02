# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Functions that values known only as the program runs call before the module's variables are bound.
class Shown:
    def __repr__(self):
        return prefix + "shown"

    def __lt__(self, other):
        return limit

    def go(self):
        return [one, prefix]


def attempt(f, *a):
    try:
        print(f(*a))
    except NameError as e:
        print("NameError:", e)


def keyed(x):
    return x * factor


things = {"s": Shown(), "f": keyed}
attempt(repr, things["s"])
attempt(lambda: things["s"].go())
attempt(lambda: sorted([things["s"], things["s"]]))
attempt(lambda: sorted([2, 1], key=keyed))
attempt(lambda: "%s" % things["s"])
attempt(lambda: list(map(things["f"], [1, 2])))
attempt(things["f"], 3)
prefix = "a "
factor = -1
limit = True
one = 1
attempt(repr, things["s"])
attempt(lambda: things["s"].go())
attempt(lambda: len(sorted([things["s"], things["s"]])))
attempt(lambda: sorted([2, 1], key=keyed))
attempt(lambda: "%s" % things["s"])
attempt(lambda: list(map(things["f"], [1, 2])))
attempt(things["f"], 3)
