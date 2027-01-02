# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Hints with no arguments whose element types every use agrees on: list[int] and the like, not lists of Anys.
class Bag:
    items: list
    def __init__(self, items: list) -> None:
        self.items = items
        self.seen: dict = {}
def total(xs: list) -> int:
    n = 0
    for x in xs:
        n += x
    return n
def double(xs: list) -> list:
    return [x * 2 for x in xs]
def count(words: list) -> dict:
    d: dict = {}
    for w in words:
        d[w] = d.get(w, 0) + 1
    return d
b = Bag([1, 2])
b.seen["a"] = 1
print(total([1, 2, 3]), double([1, 2]), count(["a", "b", "a"]), b.items, b.seen)
