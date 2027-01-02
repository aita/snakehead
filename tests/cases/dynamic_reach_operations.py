# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What may give an object an attribute, or a value of another type, costs the objects that it is used on alone (docs/design/flow-types.md, 22):
Keep has its types in spite of all that is done to a Hit (tests/checks/inferred has them)."""
from collections import defaultdict


class Keep:
    def __init__(self, n):
        self.n = n
        self.xs = [n]

    def total(self):
        t = 0
        for x in self.xs:
            t += x * self.n
        return t


class Hit:
    kind = "hit"

    def __init__(self):
        self.a = 1
        self.b = "s"


def key(a, b):
    return a + b


def pairs(a, b):
    found = defaultdict(int)
    for i in range(4):
        found[a, b] += i
        found[b, i] -= 1
    return found


h = Hit()
setattr(h, key("", "a"), 2.5)
print(h.a, h.b)
object.__setattr__(h, "a", "text")
print(h.a)
object.__setattr__(h, key("", "b"), 7)
print(h.b)
SET = setattr
SET(h, key("", "a"), [1])
print(h.a, list(map(getattr, [h, h], ["a", "b"])))
print("a" in dir(h), sorted(n for n in vars(Hit) if n == "kind"), [n for n in dir(h) if not n.startswith("_")])
print(pairs("x", 2)["x", 2], len(pairs("x", 2)))
k = Keep(3)
print(k.total())
