# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dynamic code changes lists whose hints say their items are tuples: the items are converted
to the hint's types."""

from typing import Any


def put(xs: Any, item: Any) -> None:
    xs.append(item)
    xs[0] = item
    xs.insert(1, item)
    xs += [item]
    xs[1:2] = [item, item]
    xs.reverse()


def main():
    pairs: list[tuple[int, str]] = [(1, "a"), (2, "b")]
    put(pairs, (3, "c"))
    print(pairs, [n + 1 for n, s in pairs])
    floats: list[tuple[float, float]] = [(0.5, 1.5)]
    put(floats, (2.0, 4.0))
    print(floats, sum([a / b for a, b in floats]))
    nested: list[tuple[int, tuple[str, bool]]] = []
    nested.append((1, ("x", True)))
    put(nested, (2, ("y", False)))
    print(nested, [t[1][0] for t in nested])
    rows: list[tuple[int, ...]] = [(1, 2, 3)]
    put(rows, ())
    put(rows, (4, 5))
    print(rows, [sum(r) for r in rows])
    held: list[tuple[str, list[int]]] = [("k", [1])]
    put(held, ("l", [2, 3]))
    print(held)


main()
