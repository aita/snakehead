# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Names that hold a list or something else: a union, whose list an Any made of it holds as it is."""
class T:
    def __init__(self, v, kids):
        self.v = v
        self.kids = kids

    def __repr__(self):
        return "T(%r)" % (self.v,)


def flat(x):
    if isinstance(x, list):
        return sum(x)
    return x


def names(x=None):
    if x is None:
        x = []
    elif isinstance(x, str):
        x = [x]
    x.append("end")
    return x


def pick(k):
    if k == 0:
        return T(1, [])
    if k == 1:
        return "text"
    return [1, 2, 3]


keep = ["a"]
print(flat([1, 2]), flat(3), names(), names("q"), names(keep), keep)
for i in range(3):
    p = pick(i)
    print(p, repr(p), f"{p}", isinstance(p, T), type(p).__name__)
    if isinstance(p, list):
        p.append(4)
        print(p, len(p), p[0] + 1)
    try:
        print(len(p))
    except TypeError as e:
        print(e)
vals = [1, "a", [1, 2]]
vals[2].append(3)
print(vals)
