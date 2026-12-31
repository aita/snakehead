"""Objects that are only read where they are made or given back are no objects (docs/design/value-classes.md)."""
import dataclasses
from dataclasses import dataclass


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.next: Node | None = None


class Found[T]:
    def __init__(self, new: bool, node: Node | None, old: "T | None") -> None:
        self.new = new
        self.node = node
        self.old = old


class Table[T]:
    def __init__(self) -> None:
        self.nodes: list[Node] = []
        self.values: list[T] = []

    def _find(self, n: int, value: T) -> "Found[T]":
        for i in range(len(self.nodes)):
            if self.nodes[i].n == n:
                old = self.values[i]
                self.values[i] = value
                return Found(False, None, old)
        node = Node(n)
        self.nodes.append(node)
        self.values.append(value)
        return Found(True, node, None)

    def put(self, n: int, value: T) -> T | None:
        found = self._find(n, value)
        if not found.new:
            return found.old
        node = found.node
        assert node is not None
        if len(self.nodes) > 1:
            self.nodes[-2].next = node
        return None

    def touch(self, n: int, value: T) -> int:
        self._find(n, value)
        return len(self.nodes)


@dataclass
class Split:
    head: str
    rest: list[str]
    weight: float = 0.5


def split(words: list[str]) -> Split:
    if not words:
        raise ValueError("no words")
    return Split(words[0], words[1:])


def longest(words: list[str]) -> str:
    best = ""
    while words:
        s = split(words)
        if len(s.head) * s.weight > len(best) * s.weight:
            best = s.head
        words = s.rest
    return best


def step(n: int) -> int:
    print("step", n)
    return n


class Ends:
    def __init__(self, first: Node, last: "Node | None", n: int) -> None:
        self._first = first
        self._last = last
        self._n = n


def ends(n: int) -> int:
    total = 0
    for i in range(n):
        e = Ends(Node(step(i)), None, step(i * 10))
        if e._last is None:
            total += e._first.n + e._n
    return total


# -- objects, as something else is done with them


class Pair:
    def __init__(self, a: list[int], b: list[int]) -> None:
        self.a = a
        self.b = b

    def swapped(self) -> "Pair":
        return Pair(self.b, self.a)


def pair(n: int) -> Pair:
    return Pair([n], [n, n])


def passed(p: Pair) -> int:
    return len(p.b)


class Kept:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs


def kept(n: int) -> Kept:
    return Kept([n])


def objects() -> None:
    p = pair(1)
    print(passed(p), p.a)
    q = p.swapped()
    print(q.a, q.b)
    k = kept(1)
    k.xs = [5]
    print(k.xs)
    f = kept
    m = kept(2)

    def read() -> list[int]:
        return m.xs

    print(f(3).xs, read())
    last = kept(0)
    for i in range(3):
        print(last.xs)
        last = kept(i)


class Shown:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def __repr__(self) -> str:
        return f"Shown{self.xs}"


def shown() -> Shown:
    return Shown([1])


# -- a dataclass's own ==


@dataclasses.dataclass(order=True)
class Item:
    rank: int
    name: str = "x"


@dataclass
class Measure:
    n: int
    w: float


@dataclass(eq=False)
class ById:
    n: int


@dataclass
class Listed:
    xs: list[int]


@dataclass
class Own:
    n: int

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Own) and self.n % 10 == o.n % 10


def compared() -> None:
    t = 0
    for i in range(10):
        t += Item(i % 5) == Item(3)
        t += Item(i, name="x") != Item(rank=step(i))
    print(t)
    a = Item(1, "a")
    b = Item(10**20, "a")
    c = Item(10**20)
    print(a == b, b == c, a != b, b == Item(10**20, "a"), Item(1, "a") == a)
    nan = float("nan")
    m = Measure(1, nan)
    k = Measure(1, nan)
    print(m == k, m != k, m.w == m.w)
    p = Measure(1, 0.0)
    q = Measure(1, -0.0)
    print(p == q)
    r = Measure(2, nan)
    same = r
    print(r == same)
    x = ById(1)
    y = ById(1)
    print(x == y, x != y)
    print(Listed([1]) == Listed([1]), Listed([1]) == Listed([2]))
    print(Own(3) == Own(13), Own(3) != Own(4))
    print([Item(1)] == [Item(1)], Item(2) in [Item(2)], Item(1) < Item(2))


def main() -> None:
    t: Table[str] = Table()
    print(t.put(1, "a"), t.put(2, "b"), t.put(1, "c"), t.touch(2, "d"), t.touch(3, "e"))
    print(t.values, t.nodes[0].next is t.nodes[1])
    u: Table[float] = Table()
    print(u.put(1, 1.5), u.put(1, 2.5))
    print(longest(["a", "ccc", "bb"]))
    try:
        s = split([])
        print(s.head)
    except ValueError as x:
        print(x)
    print(ends(3))
    objects()
    print(shown(), [shown()])
    compared()


main()
