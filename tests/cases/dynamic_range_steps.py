# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Loops over range(a, b, step) whose step is not known before the program runs."""


def walk(a, b, step):
    out = []
    for i in range(a, b, step):
        out.append(i)
    return out


def back(a, b, step):
    out = []
    for i in reversed(range(a, b, step)):
        out.append(i)
    return out


def doubled(n):
    """The step changes in the loop, which goes on with the first."""
    seen = []
    step = 1
    while step < n:
        for i in range(0, n, 2 * step):
            seen.append(i)
            if i > 5:
                step += 1
        step *= 2
    return seen


def leaves(n, step):
    i = -1
    for i in range(0, n, step):
        if i == 6:
            break
        if i % 4 == 0:
            continue
    else:
        return "ended", i
    return "left", i


def changed(n, step):
    out = []
    for i in range(0, n, step):
        out.append(i)
        i = 100
        n = 0
    return out, i, n


def order(log):
    def say(x):
        log.append(x)
        return x

    for i in range(say(1), say(9), say(3)):
        log.append(-i)
    return log


def given(n, step):
    for i in range(0, n, step):
        yield i
        yield -i


class Index:
    def __init__(self, n):
        self.n = n

    def __index__(self):
        return self.n


def anything(a, b, step):
    out = []
    try:
        for i in range(a, b, step):
            out.append(i)
            if len(out) > 4:
                break
    except (TypeError, ValueError) as e:
        out.append(f"{type(e).__name__}: {e}")
    return out


def main():
    for a, b in [(0, 10), (10, 0), (0, 0), (-5, 6), (3, 4)]:
        for step in [1, 2, 3, 7, 100, -1, -2, -3, -100]:
            print(a, b, step, walk(a, b, step), back(a, b, step))
    print(doubled(12), leaves(20, 2), leaves(5, 2), leaves(0, 3), changed(7, 3), order([]))
    big = 1 << 62
    print(walk(big, big + 5, 2), walk(big * 4, big * 4 - 5, -2), walk(0, big * 8, big * 3), back(-big * 2, big * 2, big))
    print(list(given(7, 3)), [i for i in range(0, 9, len("abc"))], sum(i * i for i in range(9, 0, -len("ab"))))
    try:
        walk(0, 5, len(""))
    except ValueError as e:
        print("ValueError:", e)
    for args in [(0, 9, Index(4)), (Index(1), 5, 2), (0, 9, 2.0), ("a", 9, 1), (0, 9, True), (0, None, 1), (0, 5, 0)]:
        print(anything(*args))


main()
