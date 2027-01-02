# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A mapping pattern asks the built-in len(), also where the program has a len() of its own."""


class D(dict):
    def __len__(self): return 1


def len(x):
    print("own")
    return 0


def matched(x):
    match x:
        case {"a": v, "b": w}: return v, w
        case {"a": v}: return v
        case _: return "no"


print(matched(D(a=1, b=2)), matched({"a": 1, "b": 2}), matched({}), len([1]))
