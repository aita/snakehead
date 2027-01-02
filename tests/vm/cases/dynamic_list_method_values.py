# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""pop(), insert() and the other methods of a list, called and held as values, at the ends of the list and with
arguments that are no ints."""


class Index:
    def __init__(self, n):
        self.n = n

    def __index__(self):
        return self.n


def attempt(f, *a):
    try:
        return f(*a)
    except (TypeError, IndexError, ValueError, OverflowError) as e:
        return type(e).__name__, str(e)


def called(xs, i, v):
    ys = list(xs)
    zs = list(xs)
    held = list(xs)
    insert, pop, reverse, clear, copy = held.insert, held.pop, held.reverse, held.clear, held.copy
    out = [attempt(lambda: ys.pop(i)), ys, attempt(lambda: zs.insert(i, v)), zs]
    out += [attempt(insert, i, v), list(held), attempt(pop, i), list(held), attempt(pop), reverse(), list(held)]
    twin = copy()
    out += [clear(), held, twin, twin is held]
    return out


def main():
    for turn in range(3):
        rows = []
        for xs in ([], [1], [1, "b", 2.5, None], [[1], [2]]):
            for i in (0, 1, -1, 3, 4, -4, -5, 99, -99, 1 << 50, -(1 << 50), True, Index(1), Index(1 << 70), 1 << 70, "a", 1.0, None):
                rows.append(called(xs, i, "new"))
        text = [str(r) for r in rows]
        if turn == 0:
            first = text
        assert first == text
    for r in first:
        print(r)


main()
