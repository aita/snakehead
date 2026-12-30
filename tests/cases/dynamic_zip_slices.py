# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""zip() of two slices of one list, a pair as a key again and again, and short lists that grow, sort and are cut."""

import collections


def pairs(xs):
    out = []
    for p in zip(xs[:-1], xs[1:]):
        out.append(p)
    return out


def grow(xs):
    out = []
    for a, b in zip(xs[:-1], xs[1:]):
        out.append((a, b))
        xs.append(a)
        xs[0] = 9
    return out


def live(xs, ys):
    z = zip(xs, ys)
    out = [next(z)]
    xs.append(7)
    ys.append(8)
    out += list(z)
    xs.append(1)
    ys.append(1)
    return out, list(z)


def main():
    for xs in ([], [1], [1, 2], (1, 2, 3), "abcd", b"abc", list(range(20)), range(5)):
        print(pairs(xs))
    print(grow([1, 2, 3]))
    print(live([1, 2], [3, 4]))
    print(live([1], [3, 4, 5]))
    c = collections.Counter("abracadabra")
    c["z"] += 1
    c[1, b"x"] += 2
    c[1, b"x"] += 3
    print(c["q"], c, max(c, key=lambda k: c[k]))
    d = collections.defaultdict(list)
    d["a"].append(1)
    d["a"].append(2)
    d[None] = None
    print(d, d[None])
    a = [3, 1]
    a.append(2)
    a.sort(key=lambda v: -v)
    b = a[:2]
    b.sort(key=lambda v: v)
    a.sort()
    b += a
    b.insert(0, 5)
    print(a, b, sorted(b[1:3], key=str), b[::-2])
    t = (1, [2])
    t[1].append(t[0])
    print(t, t + (3,), {t[:1]: 1})
    for bad in (5, None):
        try:
            pairs(bad)
        except TypeError as e:
            print(type(e).__name__, e)
    print([list(zip(*[[1, 2, 3]] * k)) for k in range(6)])


main()
