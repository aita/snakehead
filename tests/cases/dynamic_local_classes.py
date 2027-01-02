# snakehead: mode=python
"""Classes defined in functions, methods and functions of functions."""

import copy
from dataclasses import dataclass, field


class Base:
    def name(self):
        return "base of " + type(self).__name__


def simple(n):
    class C(object):
        """A class of the function."""

        kind = "c"

        def __init__(self, a=1):
            self.a = a

        def twice(self) -> "C":
            return C(self.a * 2)

        def __eq__(self, other):
            return isinstance(other, C) and self.a == other.a

    c = C(n)
    return c, c.twice().a, C.kind, C.__name__, C.__qualname__, c == C(n), C(1) == 1


c, *rest = simple(5)
print(rest, type(c).__qualname__, type(c).__name__, repr(type(c)))


def reduces():
    class C:
        def __init__(self):
            self.a = 1
            self.b = [2]

        def __reduce__(self):
            return (C, (), self.__dict__)

        def __setstate__(self, state):
            self.__dict__.update(state)

    c = C()
    c.a = 7
    d = copy.deepcopy(c)
    return d.a, d.b, d.b is c.b, type(d) is C


print(reduces())


def raises(v):
    class Wrong(ValueError):
        def __init__(self, what):
            super().__init__(f"wrong: {what}")
            self.what = what

    class Worse(Wrong):
        pass

    try:
        if v:
            raise Worse(v)
        raise Wrong(v)
    except Worse as e:
        return "worse", e.what, str(e), repr(e)
    except Wrong as e:
        return "wrong", e.what, str(e), repr(e)


print(raises(0), raises(3))


class Outer:
    def make(self, xs):
        class Item(Base):
            __slots__ = ("v",)

            def __init__(self, v):
                self.v = v

            def __repr__(self):
                return f"Item({self.v})"

        return [Item(x) for x in xs], (lambda x: Item(x))(0), Item

    @staticmethod
    def points():
        @dataclass
        class P:
            x: int
            tags: list = field(default_factory=list)
            y: int = 3

        p, q = P(1), P(2)
        p.tags.append("p")
        return p, q


items, zero, cls = Outer().make("ab")
print(items, zero, cls.__qualname__, items[0].name(), isinstance(zero, cls), issubclass(cls, Base))
p, q = Outer.points()
print(p, q)


def outer(k):
    def inner():
        class Deep:
            def get(self, k=2):
                return k + sum(i for i in range(k))

        return Deep()

    return inner().get(k), inner().__class__.__qualname__


print(outer(4))


def walk(n):
    class Node:
        def __init__(self, v, below=None):
            self.v = v
            self.below = below

        def __iter__(self):
            node = self
            while node is not None:
                yield node.v
                node = node.below

    top = None
    for i in range(n):
        top = Node(i, top)
    return list(top)


print(walk(4))
