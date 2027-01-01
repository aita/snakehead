# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""Loops whose values have the types that the second copy of a loop asks for, and others, and fields that are not
always set: the instructions of compiled code for these, at the limits of their fast paths."""


def attempt(f, *a):
    try:
        return f(*a)
    except (TypeError, ValueError, IndexError, AttributeError, OverflowError, ZeroDivisionError) as e:
        # (a power out of a float's range has two args, the errno and the C library's text, which is the platform's in CPython too)
        return type(e).__name__, e.args[0] if len(e.args) == 2 else str(e)


def fill(n, step):
    out = []
    v = 0.0
    for i in range(n):
        if i < v:
            v -= 1.0
        if v != i and not i >= v:
            v += 0.25
        v += step
        out.append(v)
    return out


def against(xs, limit):
    below = same = above = 0
    for x in xs:
        if x < limit:
            below += 1
        elif x == limit:
            same += 1
        elif x > limit:
            above += 1
    return below, same, above


def summed(data, n):
    t = 0
    for i in range(n):
        t += data[i] * 3 - data[-1 - i]
    return t


def copied(to, data, n, by):
    for i in range(n):
        to[i] = data[i * by] ^ 1
    return to


def masked(data, table):
    out = bytearray(len(data))
    for i in range(len(data)):
        out[i] = table[data[i]]
    return out


class Sometimes:
    kind = "class's"

    def __init__(self, n):
        self.n = n
        if n % 2 == 0:
            self.extra = n * 1.5

    def later(self, v):
        self.extra = v
        self.late = v

    def total(self, rounds):
        t = 0
        for _ in range(rounds):
            t += self.extra + self.n
        return t


class Below(Sometimes):
    def __init__(self, n):
        super().__init__(n)
        self.other = -n


class Bag:
    def __init__(self):
        self.held = []

    def add(self, x):
        self.held.append(x)
        return len(self.held)


def added(s, xs):
    last = None
    for x in xs:
        last = s.add(x)
    return last


def grown(n, v):
    out = []
    for i in range(n):
        row = []
        row.append(v)
        row.append(i)
        out.append(row)
    return out[-1], len(out)


def names(o):
    return sorted(k for k, _ in vars(o).items())


def powers(xs, k):
    return [x ** k for x in xs]


def items(t, n):
    out = []
    for i in range(-n, n):
        out.append(t[i])
    return out


def main():
    top = 1 << 53
    for turn in range(3):
        rows = [fill(9, 0.7), fill(9, 1), fill(5, True), attempt(fill, 3, "a"), fill(4, float("nan")), fill(4, 1e300), fill(3, float("inf"))]
        for limit in (2.0, 2, float("nan"), float("inf"), float(top), True, -0.0):
            rows.append(against([0, 1, 2, 3, top - 1, top, top + 1, -top - 1, 1 << 80, 2.0, float("nan"), True], limit))
        rows.append([attempt(against, [1, "a"], 1.5), attempt(against, ["a"], 1.5), attempt(against, [None], 1)])
        data = bytes(range(0, 250, 25))
        for d in (data, bytearray(data), list(data), tuple(data), [float(x) for x in data]):
            rows.append([attempt(summed, d, 10), attempt(summed, d, 11), attempt(summed, d, 0)])
        rows.append([attempt(summed, "abcdef", 3), attempt(summed, None, 3), attempt(summed, {0: 1, -1: 2, 1: 3, -2: 4}, 2)])
        for to in (bytearray(5), [0] * 5, {}, bytes(5), (0,) * 5, bytearray(3)):
            rows.append([attempt(copied, to, d, 5, 1) for d in (data, list(data), [300] * 9, [-5] * 9, ["a"] * 9, [1.0] * 9)])
        rows.append([attempt(masked, data, bytes(range(255, -1, -1))), attempt(masked, data, [1 << 70] * 256), attempt(masked, data, b"abc")])
        for o in (Sometimes(1), Sometimes(2), Below(3), Below(4)):
            rows.append([attempt(o.total, 3), o.kind, names(o)])
            o.later(7)
            rows.append([attempt(o.total, 3), getattr(o, "late", None), names(o)])
            o.extra = 0.5
            rows.append([o.total(2), names(o)])
        s, b, n = set(), Bag(), [1, 1.0, "a", None, (1, 2), 1 << 70, True]
        rows.append([added(s, n), len(s), added(b, n), b.held, attempt(added, s, [[1]]), attempt(added, frozenset(n), n), attempt(added, [], n)])
        rows.append([len({x % 7 for x in range(100)}), len(set(x * 0.5 for x in range(50)))])
        rows.append([grown(9, 0.5), grown(3, None), grown(40, "x")])
        rows.append([attempt(powers, [0.5, 2.0, 0.0], k) for k in (0.5, 2, -1.5, 1e9, float("-inf"), float("inf"))] + [attempt(powers, [2, -3, 1 << 40], 3)])
        for t in ((1, 2.5, "a"), [1, 2.5, "a"], b"abc", bytearray(b"abc"), "abc", (), range(5, 8)):
            rows.append([attempt(items, t, 3), attempt(items, t, 4), attempt(items, t, 0)])
        text = [str(r) for r in rows]
        if turn == 0:
            first = text
        if first != text:
            print("not the same", turn, [(p, q) for p, q in zip(first, text) if p != q])
    for r in first:
        print(r)


main()
