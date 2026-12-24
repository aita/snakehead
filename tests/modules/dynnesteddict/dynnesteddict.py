"""Dicts that dynamic code made, nested in what it returns, read in typed code by isinstance()."""
from typing import Any

from dynmk import make, other


def total(x: Any) -> int:
    if isinstance(x, bool):
        return 0
    if isinstance(x, int):
        return x
    if isinstance(x, dict):
        return sum([total(v) for v in x.values()])
    if isinstance(x, list):
        return sum([total(v) for v in x])
    return 0


d = make()
s = d["s"]
if isinstance(s, dict):
    n = s["n"]
    if isinstance(n, int):
        print(n)
    print(len(s), "n" in s, "z" in s, list(s))
    for k, v in s.items():
        print(k, isinstance(v, int))
print(total(d), total(d["l"]), isinstance(d["s"], dict), isinstance(d["l"], dict))
o = other()
if isinstance(o, dict):
    print("a dict")
