"""Hints written as the module's type aliases: a type with brackets that an alias in scope
stands for is written as the alias, at every level (`list[Vec]`, `dict[str, Vec]`); a type named
by one word is written as that word even where an alias stands for it (`Score: TypeAlias = int`)."""
from typing import TypeAlias

Vec = tuple[float, float]
Pair: TypeAlias = "tuple[int, str]"
Score: TypeAlias = int
history: list[Vec] = []
best: Score = 0
names: dict[str, Pair] = {}


def grow(v, k):
    g = (v[0] * k, v[1] * k)
    history.append(g)
    return g


def count(xs):
    return len(xs)


def by_name(table, key):
    return table[key]


def label(n, s):
    return (n, s)


def maybe_first(xs):
    if len(xs) == 0:
        return None
    return xs[0]


def main():
    print(grow((1.0, 2.0), 2.0), grow((0.5, 0.5), 3.0))
    print(count(history), history)
    print(by_name({"a": (1.0, 2.0)}, "a"))
    names["x"] = label(1, "one")
    print(names, best, maybe_first(history), maybe_first([]))


if __name__ == "__main__":
    main()
