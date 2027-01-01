# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A field of the type tuple[Any, ...] | None where a sequence is read: len(), a loop, an index, a copy."""
from typing import Any


class Row:
    def __init__(self) -> None:
        self.names: tuple[Any, ...] | None = None

    def fill(self, n):
        self.names = tuple([(i, None) for i in range(n)])
        return self


r = Row().fill(3)
print(len(r.names))
print(list(r.names), [x for x, _ in r.names], r.names[1], r.names[1:], r.names[-1])
print((0, None) in r.names, (5, None) in r.names)
for i, b in enumerate(r.names):
    print(i, b)
print(tuple(r.names), r.names + (9,), r.names * 2, list(zip(r.names, "abc")), list(reversed(r.names)))
p, q, s = r.names
print(p, q, s, sorted(r.names, key=lambda t: -t[0]), any(r.names), max(r.names)[0])
empty = Row()
try:
    print(len(empty.names))
except TypeError as e:
    print(e)
