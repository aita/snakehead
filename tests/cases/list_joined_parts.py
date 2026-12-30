# SPDX-License-Identifier: MIT
"""xs[a:b] + ys + zs[c:], which makes one list, and xs[a:b] = such a sum, which makes none where the part keeps its length:
of one list and of several, of bounds out of range and below zero, of ints past 64 bits, strs, objects and floats, of long
parts, and where the length changes."""


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


def to_front(xs: list[int], c: int) -> None:
    xs[:] = xs[c : c + 1] + xs[0:c] + xs[c + 1 :]


def objects_to_front(xs: list[Node], c: int) -> None:
    xs[:] = xs[c : c + 1] + xs[0:c] + xs[c + 1 :]


def joined(xs: list[int], ys: list[int], a: int, b: int) -> list[int]:
    return xs[a:b] + ys + xs[b:] + ys[-a:-b]


def grouped(xs: list[str], k: int) -> list[str]:
    return xs[:k] + (xs[k:] + xs) + xs[-k:]


def part(xs: list[float], ys: list[float], a: int, b: int) -> list[float]:
    xs[a:b] = ys[b:] + xs + ys[:a]
    xs[1:3] = ys[a : a + 1] + ys[b : b + 1]
    return xs


def shared(xs: list[Node]) -> list[int]:
    ys = xs[1:] + xs[:1]
    ys[0].n += 10
    ys[0:1] = xs[3:] + xs[:0]
    return [x.n for x in xs] + [y.n for y in ys]


def main() -> None:
    xs = list(range(8))
    for c in [0, 3, 7, 8, -1, -3, 20]:
        to_front(xs, c)
        print(xs)
    big = [2**70, 5, -(2**65)]
    to_front(big, 2)
    print(big)
    for n in [255, 512, 513, 700]:
        long = list(range(n))
        to_front(long, n - 2)
        print(long[:3], long[-2:], len(long), sum(long))
    for a, b in [(0, 2), (1, 3), (2, 1), (-2, 9), (9, -9), (2**70, -(2**70))]:
        print(joined([1, 2, 3, 4], [10, 20], a, b))
    print(grouped(["a", "b", "c"], 1), grouped([], 2))
    print(part([1.5, 2.5, 3.5], [0.5, -0.0], 0, 1), part([], [1.0], 0, 0))
    print(shared([Node(i) for i in range(4)]))
    nodes = [Node(i) for i in range(50)]
    for i in range(3000):
        objects_to_front(nodes, i % 50)
        nodes[-1:] = [Node(i)][:] + nodes[:0]
    print([x.n for x in nodes][:10], sum(x.n for x in nodes))


main()
