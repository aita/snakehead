# SPDX-License-Identifier: MIT
"""Lists that change while a for loop of dynamic code walks them."""


def walk(xs, act):
    seen = []
    n = 0
    it = iter(xs)
    for x in xs:
        seen.append(x)
        n += 1
        act(xs, n)
        if n > 60:
            break
    return seen, n


def grow(xs, n):
    if n < 40:
        xs.append(n)


def shrink(xs, n):
    if xs:
        xs.pop()


def clear(xs, n):
    if n == 3:
        xs.clear()


def insert(xs, n):
    if n < 9:
        xs.insert(0, -n)


def change(xs, n):
    if len(xs) > n:
        xs[n] = [None, "s", 1.5, 2 ** 70, True, (1,)][n % 6]


def regrow(xs, n):
    if n == 2:
        xs.clear()
        xs.extend(range(5))


def after_end(xs):
    it = iter(xs)
    out = [x for x in it]
    xs.append(99)
    for x in it:
        out.append(x)
    return out


def held(xs):
    it = iter(xs)
    out = []
    for x in it:
        out.append(x)
        for y in it:
            out.append(("in", y))
            break
    return out


def run(rounds):
    r = []
    for k in range(rounds):
        r = []
        for act in (grow, shrink, clear, insert, change, regrow, lambda xs, n: None):
            for xs in ([1, 2, 3, 4, 5, 6, 7, 8], [], ["a", 1.5], (1, 2, 3), "text", {1: 2, 3: 4}, {5}, range(4), b"ab", bytearray(b"cd")):
                try:
                    r.append(walk(xs, act))
                except Exception as e:
                    r.append((type(e).__name__, str(e)))
        r.append(after_end([1, 2, 3]))
        r.append(held(list(range(7))))
        r.append([x for x in reversed([1, 2, 3])])
    return r
