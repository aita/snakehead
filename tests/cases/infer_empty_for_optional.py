# SPDX-License-Identifier: MIT
"""An empty list, set or dict given to a parameter that takes one or None, whose items' type is then its own."""


def count(xs: list[str] | None) -> int:
    return 0 if xs is None else len(xs)


def first[T](xs: list[T] | None, d: T) -> T:
    return d if xs is None or not xs else xs[0]


def sizes(d: dict[str, int] | None, s: set[int] | None = None) -> int:
    return (0 if d is None else len(d)) + (0 if s is None else len(s))


def main():
    names = []
    print(count(names))
    names.append("a")
    print(count(names), names)
    texts = []
    print(first(texts, "none"))
    table = {}
    seen = set()
    print(sizes(table, seen))
    table["k"] = 1
    seen.add(3)
    print(sizes(table, seen), table)


main()
