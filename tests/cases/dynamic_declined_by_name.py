# SPDX-License-Identifier: MIT
# snakehead: mode=python
# NotImplemented as the answer of a special method that is called by its name, and as a value a method compares with
from typing import Any


class A:
    def __init__(self, n):
        self.n = n

    def __eq__(self, o):
        return NotImplemented

    def __truediv__(self, o) -> int:
        me: Any = self
        r = me.__eq__(o)
        return 6

    def __add__(self, o) -> bool:
        me: Any = self
        print(me == o, me.__eq__(o) is NotImplemented)
        return False


class T:
    def __eq__(self, o) -> bool:
        return NotImplemented

    def __lt__(self, o) -> bool:
        me: Any = self
        print(me.__eq__(o))
        return True


def div(a, b):
    return a / b


def add(a, b):
    return a + b


def less(a, b):
    return a < b


for a in [A(1), A(2)]:
    print(div(a, 1), div(a, a), add(a, 1))


print(less(T(), T()))
print(A(1) / 2)


class M:
    def __init__(self, n):
        self.n = n

    def __eq__(self, o):
        if not isinstance(o, M):
            return NotImplemented
        return self.n == o.n

    def __lt__(self, o):
        return NotImplemented if o is None else self.n < 3

    def __ne__(self, o):
        me: Any = self
        r = me.__eq__(o)
        if r is NotImplemented:
            return NotImplemented
        return not r

    def __le__(self, o) -> bool:
        me: Any = self
        r = me.__eq__(o)
        if r is NotImplemented:
            return False
        return True


def eq(a, b):
    return a == b, a != b, a.__eq__(b), a.__ne__(b)


for x in [M(1), M(2), 5]:
    print(eq(M(1), x))


def le(a, b):
    return a.__le__(b)


def lt(a, b):
    try:
        return a < b
    except TypeError as e:
        return str(e)


print(lt(M(1), M(2)), lt(M(1), None), M(1) <= M(1), le(M(1), 4))


def taken(o):
    return o.__eq__


for o in [M(1)]:
    f = taken(o)
    print(f(3), f(M(1)))
