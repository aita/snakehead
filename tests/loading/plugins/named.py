# SPDX-License-Identifier: MIT
"""Functions that ../named_app.py calls by this module's name, and lists that they put into its dicts."""
count = 0
kept = []


def add(i):
    return i + 1


def two(a, b=10, *, c=100):
    return a + b * 2 + c


def many(*xs, **named):
    return len(xs), sorted(named)


def typed(x: float) -> float:
    return x * 2


def bump():
    global count
    count += 1
    return count


def deep(f, n):
    return n if n == 0 else f(n - 1) + 1


def raises(i):
    if i % 3 == 2:
        raise ValueError(i)
    return i


def steps(n):
    for i in range(n):
        yield add(i)


def make(k):
    def inner(x):
        return x + k
    return inner


def seven(a, b, c, d, e, f, g):
    return (a, g), [b, c, d], {e: f}


def nine(a, b, c, d, e, f, g, h, i):
    return a + i


class Pair:
    def __init__(self, a, b):
        self.a = a
        self.b = b


def look(d):
    return len(d), sorted(d)


def put(d, k):
    d[k] = ["module"]
    d.setdefault(k + 1, []).append("made")
    d.setdefault(k + 1, ["not used"]).append("again")


def keep(d):
    kept.append(d)


def more(k, x):
    kept[0].setdefault(k, []).append(x)


def nested(d):
    d.setdefault("n", [["in"], ["side"]])[1].append("made")
    d["m"] = [["x"], []]
    d["m"][1].append("y")
