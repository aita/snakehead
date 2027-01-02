# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An operator that assigns: what it changes for another name of the object, and what it makes anew."""


class Count:
    def __init__(self, n):
        self.n = n

    def __iadd__(self, other):
        if not isinstance(other, int):
            return NotImplemented
        self.n += other
        return self

    def __add__(self, other):
        return ("add", self.n, other)


class Late:
    def __radd__(self, other):
        return ("radd", other.n if isinstance(other, Count) else other)


class Only:
    def __iadd__(self, other):
        return NotImplemented


def main():
    x = frozenset([1])
    y = x
    x |= {2}
    print(sorted(x), sorted(y), type(x).__name__, x is y)
    x &= {2}
    x -= {5}
    x ^= {3}
    print(sorted(x), type(x).__name__, y)
    s = {1}
    t = s
    s |= frozenset([2])
    s ^= {1, 4}
    s -= {4}
    print(s, t, s is t)
    a = [1]
    b = a
    a += (2,)
    a *= 2
    print(b, a is b)
    d = {"a": 1}
    e = d
    d |= {"b": 2}
    print(e, d is e)
    u = (1,)
    v = u
    u += (2,)
    u *= 2
    print(u, v)
    c = Count(1)
    held = c
    c += 2
    print(held.n, c is held)
    c += "x"
    print(c, held.n)
    c = held
    c += Late()
    print(c[0], c[1], type(c[2]).__name__)
    o = Only()
    try:
        o += 1
    except TypeError as err:
        print(err)
    o += Late()
    print(type(o).__name__, o[0])


main()
