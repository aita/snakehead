# SPDX-License-Identifier: MIT
# snakehead: mode=python
import random
from typing import Any


def value(r):
    k = r.randrange(7)
    return [1, 2 ** 70, 1.5, True, None, "s", [1]][k]


def step(r, xs: list[Any], ys: list[Any]):
    k = r.randrange(18)
    v = value(r)
    if k == 0: xs.append(v)
    elif k == 1: xs.insert(r.randrange(len(xs) + 1), v)
    elif k == 2 and xs: xs[r.randrange(len(xs))] = v
    elif k == 3 and xs: xs.pop()
    elif k == 4: xs.extend(ys)
    elif k == 5: xs += [v, v]
    elif k == 6: xs[1:3] = ys[:4]
    elif k == 7: xs.clear()
    elif k == 8: xs.reverse()
    elif k == 9: xs[::2] = [v] * len(xs[::2])
    elif k == 10: del xs[1:2]
    elif k == 11: xs = xs + ys
    elif k == 12: xs = xs * 2
    elif k == 13: xs = [v if x is None else x for x in xs]
    elif k == 14: xs = sorted(xs, key=lambda x: str(x))
    elif k == 15: xs.sort(key=lambda x: -len(str(x)))
    elif k == 16: xs = list(ys)
    elif k == 17 and xs and isinstance(xs[0], int): xs[0] += 2 ** 61
    return xs[:12]


def main():
    r = random.Random(5)
    lists: list[Any] = [[] for _ in range(400)]
    h = 0
    for n in range(300000):
        i = r.randrange(400)
        lists[i] = step(r, lists[i], lists[r.randrange(400)])
        h = (h * 31 + len(lists[i])) % 1000003
    print(h, sum(len(x) for x in lists))


main()
