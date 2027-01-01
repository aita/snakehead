# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""copy.deepcopy() of objects with __reduce__ that give their __dict__, and what __dict__ is after changes."""
import copy


class Kept:
    def __init__(self):
        self.a = 1
        self.b = [1, [2]]

    def __reduce__(self):
        return Kept, (), self.__dict__

    def __setstate__(self, state):
        self.__dict__.update(state)


class Flat:
    def __init__(self, a=0):
        self.a = a
        self.b = "b"

    def __reduce__(self):
        return Flat, (self.a,), self.__dict__


class Bare:
    def __init__(self):
        self.n = 3

    def __reduce__(self):
        return Bare, ()


class Slotted:
    __slots__ = ("x",)

    def __init__(self):
        self.x = 1


def main():
    k = Kept()
    k.b.append(k.b[1])
    c = copy.deepcopy(k)
    print(c.a, c.b, c.b is k.b, c.b[1] is c.b[2], c.b[1] is k.b[1])
    for i in range(3):
        f = Flat(i)
        f.b = None if i == 1 else i * 0.5
        g = copy.deepcopy(f)
        print(g.a, g.b, g.__dict__, vars(g) == vars(f), g is f)
    k.a = k
    c = copy.deepcopy(k)
    print(c.a is c, c is k)
    print(copy.deepcopy(Bare()).n, copy.copy(Flat(7)).__dict__)
    f = Flat(1)
    f.late = 5
    print(f.__dict__, copy.deepcopy(f).late, list(vars(f).items()))
    d = f.__dict__
    d.update({"a": 8, "late": [1]})
    print(f.a, f.late, len(d), "b" in d)
    x = [Flat(2).__dict__] * 2
    y = copy.deepcopy(x)
    print(y, y[0] is y[1])


main()
