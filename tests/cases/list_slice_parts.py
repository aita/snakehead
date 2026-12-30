# SPDX-License-Identifier: MIT
"""xs[a:b] = ys[c:d:k], which goes without a list between where the part keeps its length: of one list and of two, of ints past 64 bits,
strs and objects, of short parts and long ones, and where the length changes."""


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


def turned(xs: list[int], k: int) -> list[int]:
    xs[: k + 1] = xs[k::-1]
    return xs


def parts(xs: list[int], ys: list[int], a: int, b: int, c: int, d: int) -> list[int]:
    xs[a:b] = ys[c:d]
    xs[a:b] = ys[d:c:-1]
    xs[b:a] = ys[c:d:2]
    ys[a:b] = xs[c:d]
    ys[c:] = ys[:d]
    return xs + ys


def nodes(xs: list[Node], k: int) -> list[int]:
    xs[:k] = xs[k - 1 :: -1]
    xs[1:3] = [Node(100), Node(200)][0:2]
    kept = xs[0]
    xs[0:2] = xs[1:3]
    for i in range(300):
        xs[k:] = xs[:k]
        xs[-1:] = [Node(i)][:]
    return [x.n for x in xs] + [kept.n]


def main() -> None:
    print(turned([1, 2, 3, 4, 5], 2), turned([1, 2, 3], 9), turned([1, 2, 3], -1), turned([], 0))
    print(turned(list(range(40)), 31)[:5], turned(list(range(40)), 32)[:5], turned(list(range(40)), 39)[-3:])
    print(turned([2**70, 1, -(2**65), 4], 2))
    for a, b, c, d in [(0, 3, 1, 4), (1, 3, 0, 5), (-2, 9, -3, 9), (3, 1, 1, 3), (0, 0, 0, 0), (0, 2, 2, 0)]:
        print(parts([1, 2, 3, 4, 5, 6], [10, 20, 30, 40, 50], a, b, c, d))
    print(nodes([Node(i) for i in range(8)], 4))
    words = ["a" + str(i) for i in range(6)]
    words[:3] = words[2::-1]
    words[1:4] = words[3:6]
    print(words)
    try:
        step = len(words) - len(words)
        words[:2] = words[::step]
    except ValueError as e:
        print(e)


main()
