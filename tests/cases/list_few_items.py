# SPDX-License-Identifier: MIT
"""Short lists and tuples: grown past the room they were made with, sorted, cut and kept while others die."""


def by_last(x: tuple[int, str]) -> str:
    return x[1]


def grown(n: int) -> list[int]:
    xs = [n, n + 1]
    for i in range(n):
        xs.append(i)
    xs.sort(key=lambda v: -v)
    return xs[1:4]


def main() -> None:
    kept: list[list[int]] = []
    for i in range(300):
        part = grown(i % 7)
        part.insert(0, i)
        if i % 50 == 0:
            kept.append(part)
    print(kept)
    names = [(2, "b"), (1, "c"), (3, "a")]
    names.sort(key=by_last)
    first = names[:1]
    names.clear()
    names += first
    names.extend(first)
    print(names, first, sorted(names, reverse=True))
    words = ["x", "y"]
    other = words.copy()
    words.reverse()
    words.sort()
    other[0:1] = ["p", "q", "r"]
    print(words, other, other[::-1], other[-2:])
    nested = [[1], [2, 3]]
    nested.sort(key=len, reverse=True)
    nested[0].append(4)
    print(nested, [x for row in nested for x in row])


main()
