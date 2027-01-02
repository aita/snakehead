# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A dict[str, None] of typed code in dynamic code's hands, and one written in it."""
import nones


def show(x):
    print(x, len(x), list(x))


t = nones.table()
show(t)
show([1])
show("ab")
for x in [t, {"k": 1}]:
    x["c"] = None
    print("a" in x, x.get("a", 2), x.get("z", 3), x["c"], list(x.items()), list(x.values()), x == {"a": None, "b": None, "c": None})
    print(x.pop("c"), x.setdefault("d"), sorted(x), dict(x), x.copy(), repr(x))
    x.update({"e": None})
    del x["e"]
    print(x, bool(x), x | {"f": None})
print(nones.count(t))


class Held:
    def __init__(self):
        self.rate = 1.5


def given(o, name):
    vars(o).update({name: None})


h = Held()
given(h, "rate")
print(h.rate, vars(h))
