# SPDX-License-Identifier: MIT
"""Typed code that calls functions in python mode: what it gives them stays as it is, an int for a hint of float too, and what has no hint
comes back as an Any, which isinstance() tells."""
from typing import Any

import hinted
from hinted import area

print(hinted.area(2.5))
n = 4
print(area(n) / 3, area(True) / 3, hinted.area(2) / 3)
print(hinted.first([1, 2]) / 2)
twice: Any = hinted.unhinted(2)
if isinstance(twice, int):
    print(twice + 1)
for x in (hinted.unhinted("a"), hinted.unhinted(1.5)):
    if isinstance(x, str):
        print(x.upper())
    elif isinstance(x, float):
        print(x + 0.5)
hinted.unhinted(3)
print(hinted.flag(7))
hinted.flag(True)
hinted.dflt()
hinted.dflt(2)
p = hinted.P(2)
p.grow(1)
w = p.w
if isinstance(w, int):
    print(w * 2)
c = hinted.COUNT
if isinstance(c, int):
    print(c + 1)
print(hinted.LIMIT + 1)
