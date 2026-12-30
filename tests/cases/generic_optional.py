# `T | None` of a type parameter: for each T what `X | None` is for that X outside generics, one flat union as in Python.
# T a class, an int, a str, a float, a bool, an enum, a frozen dataclass, a list, a function, an optional and a union.
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from enum import Enum


class Obj:
    def __init__(self, v: int) -> None:
        self.v = v
        self.peer: Obj | None = None

    def __repr__(self) -> str:
        return f"Obj({self.v})"


class Eq:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Eq) and other.v == self.v

    def __hash__(self) -> int:
        return hash(self.v)

    def __repr__(self) -> str:
        return f"Eq({self.v})"


@dataclass(frozen=True)
class Pt:
    x: int
    y: float


class Color(Enum):
    RED = 1
    BLUE = 2


class Vector[T]:
    def __init__(self, size: int = 2) -> None:
        self.storage: list[T | None] = []
        self.first = 0
        self.last = 0
        for _ in range(size):
            self.storage.append(None)

    def at(self, i: int) -> T | None:
        if i >= len(self.storage):
            return None
        return self.storage[i]

    def append(self, x: T) -> None:
        if self.last >= len(self.storage):
            for _ in range(len(self.storage)):
                self.storage.append(None)
        self.storage[self.last] = x
        self.last += 1

    def remove_first(self) -> T | None:
        if self.first == self.last:
            return None
        self.first += 1
        x = self.storage[self.first - 1]
        self.storage[self.first - 1] = None
        return x

    def for_each(self, f: Callable[[T], None]) -> None:
        for i in range(self.first, self.last):
            e = self.storage[i]
            if e is not None:
                f(e)

    def count_none(self) -> int:
        return sum(1 for e in self.storage if e is None)


class Node[T]:
    def __init__(self, value: T, other: T | None, next: "Node[T] | None") -> None:
        self.value = value
        self.other = other
        self.next = next

    def either(self) -> T:
        # (a field narrowed and read again)
        if self.other is not None:
            return self.other
        return self.value

    def __repr__(self) -> str:
        return f"Node({self.value!r}, {self.other!r}, {self.other})"


class Entry[V]:
    def __init__(self, key: str, value: V | None, next: "Entry[V] | None") -> None:
        self.key = key
        self.value = value
        self.next = next


class Map[V]:
    def __init__(self) -> None:
        self.buckets: list[Entry[V] | None] = []
        for _ in range(4):
            self.buckets.append(None)
        self.plain: dict[str, V] = {}

    def slot(self, key: str) -> int:
        return len(key) % len(self.buckets)

    def get(self, key: str, otherwise: V | None = None) -> V | None:
        e = self.buckets[self.slot(key)]
        while e is not None:
            if e.key == key:
                return e.value
            e = e.next
        return otherwise

    def put(self, key: str, value: V) -> None:
        i = self.slot(key)
        self.buckets[i] = Entry(key, value, self.buckets[i])
        self.plain[key] = value

    def from_dict(self, key: str) -> V | None:
        return self.plain.get(key)

    def take(self, key: str) -> V | None:
        return self.plain.pop(key, None)


@dataclass
class Held[T]:
    value: T | None
    pair: tuple[T | None, int]
    more: list[T | None] = field(default_factory=list)


def first_or[T](xs: list[T], d: T | None = None) -> T | None:
    for x in xs:
        return x
    return d


def has[T](xs: list[T]) -> bool:
    return first_or(xs) is not None


def through[T](x: T | None, f: Callable[[T | None], str]) -> str:
    return f(x)


def pairs[T](xs: list[T]) -> list[tuple[T | None, int]]:
    out: list[tuple[T | None, int]] = [(None, -1)]
    for i, x in enumerate(xs):
        out.append((x, i))
    return out


def spaced[T](xs: list[T]) -> Iterator[T | None]:
    for x in xs:
        yield x
        yield None


def last_seen[T](xs: list[T]) -> T | None:
    seen: T | None = None

    def look(x: T) -> None:
        nonlocal seen
        seen = x

    for x in xs:
        look(x)
    return seen


def same[T: (int, str)](a: T | None, b: T | None) -> bool:
    return a == b


def pick[T](c: bool, x: T) -> T | None:
    return x if c else None


def nested[T](x: T | None) -> T | None:
    # T is itself `T | None` in the call
    return first_or([x])


def text[T: (int, str)](x: T | None) -> str:
    return f"{x} {x!r} " + str(x) + " " + repr(x)


def drive[T](name: str, xs: list[T], show: Callable[[T | None], str]) -> None:
    v: Vector[T] = Vector()
    for x in xs:
        v.append(x)
    print(name, v.last, v.count_none(), v.at(0) is None, v.at(99) is None)
    seen: list[T] = []
    v.for_each(seen.append)
    print(" seen", len(seen), show(v.at(1)), show(v.at(99)))
    n = 0
    while v.first != v.last:
        o = v.remove_first()
        if o is None:
            n += 100
        else:
            n += 1
    print(" removed", n, v.remove_first() is None, v.count_none())
    h: Node[T] | None = None
    for i, x in enumerate(xs):
        h = Node(x, pick(i % 2 == 0, x), h)
    while h is not None:
        print(" node", show(h.value), show(h.other), show(h.either()), h.other is None)
        h = h.next
    m: Map[T] = Map()
    for i, x in enumerate(xs):
        m.put("k" * i, x)
    print(" map", show(m.get("")), show(m.get("k")), show(m.get("none")), show(m.get("none", xs[0])))
    print(" dict", show(m.from_dict("k")), show(m.from_dict("none")), show(m.take("k")), show(m.take("k")))
    print(" first", show(first_or(xs)), show(first_or(xs[:0])), show(first_or(xs[:0], xs[0])), has(xs), has(xs[:0]))
    print(" pairs", [(show(x), i) for x, i in pairs(xs)[:3]])
    print(" spaced", [x is None for x in spaced(xs)])
    print(" last", show(last_seen(xs)), show(last_seen(xs[:0])))
    print(" nested", show(nested(xs[0])), show(nested(first_or(xs[:0]))))


def negated(n: int) -> int:
    return -n


def maybe_int(n: int) -> int | None:
    return n if n else None


def garbage() -> None:
    # what only a `T | None` holds stays alive across collections
    v: Vector[Obj] = Vector()
    held: list[Held[Eq]] = []
    for i in range(300):
        v.append(Obj(i))
        o = v.at(i)
        if o is not None:
            o.peer = first_or([Obj(-i)])
        held.append(Held(Eq(i), (Eq(i + 1), i), [Eq(i + 2), None]))
    t = 0
    while True:
        o = v.remove_first()
        if o is None:
            break
        p = o.peer
        t += o.v - (p.v if p is not None else 0)
    for h in held:
        a, b = h.pair
        c = h.more[0]
        if h.value is not None and a is not None and c is not None:
            t += h.value.v + a.v + c.v + b
    print("garbage", t)


def main() -> None:
    drive("Obj", [Obj(1), Obj(2), Obj(3)], lambda x: repr(x))
    drive("Eq", [Eq(1), Eq(2), Eq(1)], lambda x: repr(x))
    drive("int", [7, 0, 1 << 70], lambda x: repr(x))
    drive("str", ["a", "", "ccc"], lambda x: repr(x))
    drive("float", [0.0, 1.5], lambda x: repr(x))
    drive("bool", [False, True], lambda x: repr(x))
    drive("Color", [Color.RED, Color.BLUE], lambda x: repr(x))
    drive("Pt", [Pt(1, 2.0), Pt(3, 4.0)], lambda x: repr(x))
    drive("list", [[1], [2, 3]], lambda x: repr(x))
    some: list[int | None] = [None, 5, None, 0]
    drive("int | None", some, lambda x: repr(x))
    objs: list[Eq | None] = [Eq(4), None, None]
    drive("Eq | None", objs, lambda x: repr(x))
    mixed: list[int | str] = ["s", 3, "t"]
    drive("int | str", mixed, lambda x: repr(x))
    three: list[int | str | None] = [None, "s", 3]
    drive("int | str | None", three, lambda x: repr(x))
    print(has(some), has([Obj(1)]), first_or(some) is None, first_or([Obj(3)]) is None)
    print(through(Eq(1), lambda x: "none" if x is None else str(x.v)), through(maybe_int(0), lambda x: "none" if x is None else str(x)))
    print({first_or([Pt(1, 2.0)]): 1, first_or([Pt(1, 2.0)][:0]): 2}, {first_or([1]): 1, first_or([2][:0]): 2}[None])
    f = first_or([negated])
    print(f is None, f(-3) if f is not None else 0)
    print(same(1, 1), same(1, None), same(None, "a"), same("a", "b"), same("a", "a"))
    print(text(3), text("a"), text(first_or(["a"][:0])))
    held: Held[Eq] = Held(Eq(1), (None, 1), [Eq(2), None])
    print(held)
    held.value = None
    other: Held[Eq] = Held(None, (None, 1), [Eq(2), None])
    print(held, held == other)
    other.value = Eq(1)
    print(held == other)
    ints: Held[int] = Held(3, (4, 1), [None, 5])
    floats: Held[float] = Held(3.0, (0.5, 1), [None, 1e30])
    colors: Held[Color] = Held(Color.RED, (Color.BLUE, 1), [None, Color.RED])
    print(floats, colors)
    strs: Held[str] = Held("a", (None, 1))
    print(ints, strs, Node(Eq(1), None, None), [Node("a", "b", None)], Node(1.5, 2.5, None), Node(Color.RED, None, None), Node([1], [2], None))
    garbage()


main()
