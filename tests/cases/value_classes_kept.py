"""Ordinary classes that would be held by value (docs/design/value-classes.md) but for one use: each prints what only an
object can."""
from __future__ import annotations

from typing import Callable, Iterator, Protocol, TypeVar

T = TypeVar("T")


class Stored:
    def __init__(self, x: int) -> None:
        self.x = x


class Counted:
    def __init__(self, x: int) -> None:
        self.x = x


class Looped:
    def __init__(self, x: int) -> None:
        self.x = x


class Unpacked:
    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y


class ByField:
    def __init__(self, x: int) -> None:
        self.x = x


class Holds:
    def __init__(self, b: ByField) -> None:
        self.b = b


class Same:
    def __init__(self, x: int) -> None:
        self.x = x


class InList:
    def __init__(self, x: int) -> None:
        self.x = x


# Each is equal to nothing by its __eq__; CPython's containers ask for the same object first and find it, and do not find another
# made of the same number. A value has no identity: the other would be found too.


class NeverIn:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class NeverIndex:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class NeverCount:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class NeverRemoved:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class NeverKey:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class NeverMember:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class NeverList:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class NeverTuple:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class Key:
    def __init__(self, x: int) -> None:
        self.x = x


class Member:
    def __init__(self, x: int) -> None:
        self.x = x


class Named(Protocol):
    x: int


class Seen:
    def __init__(self, x: int) -> None:
        self.x = x


class Anything:
    def __init__(self, x: int) -> None:
        self.x = x


class Generic1:
    def __init__(self, x: int) -> None:
        self.x = x


class Typed:
    def __init__(self, x: int) -> None:
        self.x = x


class SetByName:
    def __init__(self, x: int) -> None:
        self.x = x


class Made:
    def __init__(self, x: int) -> None:
        self.x = x


class Base:
    def __init__(self, x: int) -> None:
        self.x = x

    def who(self) -> str:
        return "base"


class Below(Base):
    def who(self) -> str:
        return "below"


class Self1:
    def __init__(self, x: int) -> None:
        self.x = x

    def grow(self) -> Self1:
        self.x += 1
        return self


class Aliased:
    def __init__(self, x: int) -> None:
        self.x = x

    def grow(self) -> None:
        me = self
        me.x += 1


class Next:
    def __init__(self, x: int, after: Next | None) -> None:
        self.x = x
        self.after = after


class Text:
    def __init__(self, x: str) -> None:
        self.x = x


def pick(a: T, b: T) -> T:
    return a


def set_x(o: Stored, x: int) -> None:
    o.x = x


def each(n: int) -> Iterator[Counted]:
    c = Counted(n)
    for _ in range(3):
        yield c


def named(o: Named) -> int:
    return o.x


def through(o: object) -> bool:
    return isinstance(o, Anything)


def neverin() -> None:
    n = NeverIn(1)
    print(n in [n], NeverIn(1) in [n])


def neverindex() -> None:
    n = NeverIndex(1)
    ns = [n]
    print(ns.index(n))
    try:
        print(ns.index(NeverIndex(1)))
    except ValueError:
        print("no other")


def nevercount() -> None:
    n = NeverCount(1)
    print([n, n].count(n), [n].count(NeverCount(1)))


def neverremoved() -> None:
    n = NeverRemoved(1)
    ns = [n, n]
    ns.remove(n)
    try:
        ns.remove(NeverRemoved(1))
    except ValueError:
        print("no other")
    print(len(ns))


def neverkey() -> None:
    n = NeverKey(1)
    d = {n: 1}
    print(n in d, d[n], d.get(n), d.get(NeverKey(1)))


def nevermember() -> None:
    n = NeverMember(1)
    s = {n}
    s.add(n)
    print(len(s), n in s, len({n, NeverMember(1)}))


def neverlist() -> None:
    n = NeverList(1)
    print([n] == [n], [n] == [NeverList(1)])


def nevertuple() -> None:
    n = NeverTuple(1)
    print((n, 1) == (n, 1), (n, 1) == (NeverTuple(1), 1))


def main() -> None:
    s = Stored(1)
    t = s
    set_x(t, 5)
    print(s.x, t.x)

    for c in each(3):
        c.x += 1
        print(c.x, end=" ")
    print()

    o = Looped(0)
    p = o
    for j in range(4):
        o.x += j
    print(p.x)

    u = Unpacked(1, 2)
    v = u
    u.x, u.y = u.y, u.x
    print(v.x, v.y)

    h = Holds(ByField(1))
    b = h.b
    h.b.x = 7
    print(b.x)

    x = Same(1)
    y = Same(1)
    print(x is x, x is y, x is not y)

    i = InList(1)
    print(i in [i], InList(1) in [i], [i].index(i), [i, i].count(i), [i] == [i], [i] == [InList(1)])

    neverin()
    neverindex()
    nevercount()
    neverremoved()
    neverkey()
    nevermember()
    neverlist()
    nevertuple()

    k = Key(1)
    d = {k: "one"}
    print(k in d, Key(1) in d, d[k])
    m = Member(1)
    print(len({m, m}), len({m, Member(1)}))

    q = Seen(3)
    print(named(q), q.x)
    a = Anything(1)
    print(through(a))
    r = Generic1(1)
    pick(r, Generic1(1)).x = 6
    print(r.x)
    w = Typed(1)
    print(type(w).__name__, type(w) is Typed)

    z = SetByName(1)
    z2 = z
    setattr(z, "x", 9)
    print(z2.x, getattr(z, "x"))

    make: Callable[[int], Made] = Made
    print(make(4).x)

    bs: list[Base] = [Base(1), Below(2)]
    print([j.who() for j in bs])

    s1 = Self1(1)
    s2 = s1.grow()
    print(s1.x, s1.grow() is s2)
    al = Aliased(1)
    al2 = al
    al.grow()
    print(al2.x)

    chain = Next(1, Next(2, None))
    if chain.after is not None:
        chain.after.x = 5
        print(chain.after.x)
    print(Text("a").x)


main()
