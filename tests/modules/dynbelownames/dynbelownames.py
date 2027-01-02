# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Classes below dict and list, and plain ones of the same names in other modules; bases by import, alias, package, nested class."""
import shop
import inner
import inner.sub as ps
from inner import Bag as PBag, Held, Again
from again import Star
class Bag(dict):
    def get(self, k, d=None): return "own " + k
class Outer:
    class Bag(list):
        def __init__(self): self.append(3)
class Below(shop.Bag):
    def __iter__(self): return iter([4])
class B2(Bag):
    def __init__(self): self["z"] = 1
class B3(PBag):
    def __init__(self): self["y"] = 1
class B4(ps.Deep):
    def __init__(self): self["x"] = 1
class B5(Again):
    def __init__(self): self["w"] = 1
class B6(Star):
    def __init__(self): self.append(1)
def isd(x): return isinstance(x, dict)
print(list(shop.Bag()), shop.Bag().get("x"), Bag(a=1), Bag().get("x"), list(shop.Thing()), isd(shop.Bag()), isd(shop.Thing()))
print(Outer.Bag(), list(Below()), B2(), B2().get("q"), B3(), B4(), B5(), Held().n, B6(), isd(Held()))
class B7(inner.sub.Deep):
    def __init__(self): self["v"] = 1
class B8(inner.near.Deep):
    def __init__(self): self["u"] = 1
class B9(inner.far.sub.Bag):
    def __init__(self): self["t"] = 1
print(B7(), B8(), B9())
