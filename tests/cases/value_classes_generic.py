"""Classes held by value that are given to generic code, or have a base of methods alone (docs/design/value-classes.md)."""
from typing import Callable


class Ordered:
    """What a key of a Chain has."""

    def compare_to(self, other: "Ordered") -> int:
        raise NotImplementedError


class Point(Ordered):
    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y

    def plus(self, o: "Point") -> "Point":
        return Point(self.x + o.x, self.y + o.y)

    def compare_to(self, other: Ordered) -> int:
        assert isinstance(other, Point)
        if self.x < other.x:
            return -1
        return 1 if self.x > other.x else 0


class Number(Ordered):
    def __init__(self, value: int) -> None:
        self._value = value

    def compare_to(self, other: "Ordered") -> int:
        if not isinstance(other, Number):
            raise TypeError("no Number")
        return self._value - other._value


class Counted(Ordered):
    """An object: it changes."""

    def __init__(self, n: int) -> None:
        self.n = n
        self.hits = 0

    def compare_to(self, other: Ordered) -> int:
        assert isinstance(other, Counted)
        self.hits += 1
        return self.n - other.n


class Node[K: Ordered, T]:
    def __init__(self, key: K, value: T) -> None:
        self.key = key
        self.value = value
        self.next: Node[K, T] | None = None


def last[K: Ordered, T](n: Node[K, T]) -> "Node[K, T]":
    while n.next is not None:
        n = n.next
    return n


def least[K: Ordered](a: K, b: K) -> K:
    return a if a.compare_to(b) <= 0 else b


class Chain[K: Ordered, T]:
    def __init__(self) -> None:
        self.head: Node[K, T] | None = None

    def put(self, key: K, value: T) -> T | None:
        n = self.head
        while n is not None:
            if key.compare_to(n.key) == 0:
                old = n.value
                n.value = value
                return old
            n = n.next
        new = Node(key, value)
        if self.head is None:
            self.head = new
        else:
            last(self.head).next = new
        return None

    def each(self, f: Callable[[K, T], None]) -> None:
        n = self.head
        while n is not None:
            f(n.key, n.value)
            n = n.next

    def first(self) -> K:
        if self.head is None:
            raise LookupError("an empty Chain")
        return self.head.key

    def ends(self) -> bool:
        return self.head is not None and last(self.head) is self.head


def chains() -> None:
    c: Chain[Point, Point] = Chain()
    d: Chain[Counted, Point] = Chain()
    e: "Chain[Number, Chain[Point, int]]" = Chain()
    p = Point(0.0, 1.0)
    for i in range(5):
        p = p.plus(Point(1.0, 2.0))
        print(c.put(p, p) is None, d.put(Counted(i % 3), p) is None, c.ends())
        inner: Chain[Point, int] = Chain()
        inner.put(p, i)
        inner.put(least(p, c.first()), -i)
        was = e.put(Number(i % 2), inner)
        if was is not None:
            print("was", was.first().x)
    old = c.put(Point(3.0, 0.0), Point(9.0, 9.0))
    if old is not None:
        print(old.x, old.y)

    def show(k: Point, v: Point) -> None:
        print(k.x, k.y, v.x)

    c.each(show)
    d.each(lambda k, v: print(k.n, k.hits, v.y))
    print(least(Number(4), Number(3))._value, least(Counted(4), Counted(5)).hits)
    try:
        nothing: Chain[Number, int] = Chain()
        nothing.first()
    except LookupError as x:
        print(x)


# -- given for a type parameter without a bound


class Cell:
    def __init__(self, n: int, w: float = 0.5) -> None:
        self.n = n
        self.w = w


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item
        self.all: list[T] = [item]

    def swap(self, item: T) -> T:
        old = self.item
        self.item = item
        self.all.append(item)
        return old


class Pair[T]:
    def __init__(self, a: T, b: T) -> None:
        self.a = Box(a)
        self.b = Box(b)


def boxes() -> None:
    b = Box(Cell(1))
    print(b.swap(Cell(2)).n, b.item.w, len(b.all))
    q = Pair(Cell(3), Cell(4, 1.5))
    print(q.a.item.n, q.b.item.w)


# -- objects, for what generic code does with them


class InList:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, o: object) -> bool:
        return isinstance(o, InList) and self.n == o.n


def holds[T](xs: list[T], x: T) -> bool:
    return x in xs


class Passed:
    def __init__(self, n: int) -> None:
        self.n = n


def through[T](x: T, y: T) -> bool:
    return holds([x], y)


class Moved:
    def __init__(self, n: int) -> None:
        self.n = n


def move[T: Moved](x: T) -> T:
    x.n += 1
    return x


def objects() -> None:
    p = Passed(1)
    print(through(p, p), through(p, Passed(1)))
    i = InList(1)
    print(holds([i], InList(1)), holds([i], InList(2)))
    m = Moved(1)
    print(move(m).n, m.n)


# -- objects, for what is done with their base


class Shape:
    def area(self) -> float:
        raise NotImplementedError


class Square(Shape):
    def __init__(self, a: float) -> None:
        self.a = a

    def area(self) -> float:
        return self.a * self.a


class Round(Shape):
    def __init__(self, r: float) -> None:
        self.r = r

    def area(self) -> float:
        return 3.0 * self.r * self.r


class Tested:
    def kind(self) -> str:
        return "tested"


class Test(Tested):
    def __init__(self, n: int) -> None:
        self.n = n

    def kind(self) -> str:
        return "test"


class Partly:
    def one(self) -> int:
        return 1

    def two(self) -> int:
        return 2


class Part(Partly):
    def __init__(self, n: int) -> None:
        self.n = n

    def one(self) -> int:
        return self.n


class Named:
    def name(self) -> str:
        return "?"


class Tag(Named):
    def __init__(self, n: int) -> None:
        self.n = n

    def name(self) -> str:
        return f"tag {self.n}"


class Holder[T: Named]:
    def __init__(self, x: T) -> None:
        self.x = x

    def __repr__(self) -> str:
        return f"{type(self).__name__} of {self.x.name()}"


def bases() -> None:
    shapes: list[Shape] = [Square(2.0), Round(1.0)]
    print(sum((s.area() for s in shapes), 0.0))
    t = Test(1)
    print(isinstance(t, Tested), t.kind())
    q = Part(5)
    print(q.one(), q.two())
    print(Holder(Tag(3)))


# -- fields of another name than the parameter's


class Hidden:
    def __init__(self, n: int, w: float) -> None:
        self._n = n
        self._w = w

    def both(self) -> float:
        return self._n + self._w


class ByName:
    def __init__(self, n: int) -> None:
        self._n = n


class Mirror:
    def __init__(self, a: int, b: int) -> None:
        self.b = a
        self.a = b


def renamed() -> None:
    print(Hidden(1, 0.5).both(), ByName(n=2)._n)
    m = Mirror(1, 2)
    print(m.a, m.b)


chains()
boxes()
objects()
bases()
renamed()
