# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An empty dict first asked for a str: a key of another type is looked for in it, and put into it, by dynamic code."""
from typing import Any


class Cell:
    def __init__(self, n):
        self.n = n


a = {}


def held(x):
    return a if x else b"x"


try:
    print(a["a"])
except KeyError as e:
    print("KeyError", e)
print(held(1).pop(-4, None), held(1).get(3), 5 in held(1))
held(1)[2] = Cell(7)
print(len(a), a[2].n)

hinted: dict[str, Any] = {"k": 1}
h = [hinted, 1][0]
for f in (lambda: h.get(3), lambda: 5 in h, lambda: h.pop(4, None), lambda: h[5], lambda: h.pop(6), lambda: h.pop("k")):
    try:
        print(f())
    except KeyError as e:
        print("KeyError", e)
