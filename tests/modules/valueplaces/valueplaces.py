"""A frozen dataclass of values given to a call from a place that the call assigns: a module variable, an object's field, an
optional, a variable shared with a closure. The callee sees the object it was given, and so does a method its own self."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Callable, Iterator, NamedTuple, TypeVar

import geo

BIG = 10**30


@dataclass(frozen=True)
class V:
    x: int
    y: float = 0.5

    def go(self) -> int:
        set_g(50)
        return self.x

    def on(self, h: H) -> int:
        h.fill(60)
        return self.x

    def put(self, put: Callable[[], None]) -> int:
        put()
        return self.x

    def __add__(self, o: V) -> int:
        set_g(70)
        return self.x * 1000 + o.x

    def __lt__(self, o: V) -> bool:
        set_g(71)
        return self.x < o.x

    def __len__(self) -> int:
        set_g(72)
        return self.x

    def __bool__(self) -> bool:
        set_g(73)
        return self.x > 5

    def __contains__(self, k: int) -> bool:
        set_g(74)
        return self.x == k

    def __getitem__(self, k: int) -> int:
        set_g(75)
        return self.x + k

    def __call__(self, k: int) -> int:
        set_g(76)
        return self.x + k

    def each(self) -> Iterator[int]:
        yield self.x
        set_g(77)
        yield self.x


@dataclass(frozen=True)
class Shown:
    x: int

    def __repr__(self) -> str:
        global shown
        shown = Shown(self.x + 1)
        waste = [str(i) for i in range(40)]
        return f"S{self.x}{len(waste)}"

    def __eq__(self, o: object) -> bool:
        global shown
        shown = Shown(self.x + 1)
        return isinstance(o, Shown) and self.x == o.x

    def __hash__(self) -> int:
        global shown
        shown = Shown(self.x + 1)
        return self.x


@dataclass(frozen=True)
class W:
    v: V
    n: int


class H:
    def __init__(self, x: int) -> None:
        self.v = V(new(x))
        self.o: V | None = V(new(x))
        self.w = W(V(new(x)), 1)
        self.t = (V(new(x)), 2)

    def fill(self, x: int) -> None:
        self.v = V(x)
        self.o = None
        self.w = W(V(x), 2)
        self.t = (V(x), 3)
        churn()

    def go(self, v: V) -> int:
        self.fill(40)
        return v.x

    def nested(self, w: W) -> int:
        self.fill(41)
        return w.v.x * 10 + w.n


class Made:
    def __init__(self, v: V) -> None:
        set_g(80)
        self.x = v.x


class Base:
    def take(self, v: V) -> int:
        return v.x


class Below(Base):
    def take(self, v: V) -> int:
        set_g(81)
        return v.x


g = V(1)
maybe: V | None = V(1)
shown = Shown(1)
pair = (V(1), V(2))


def churn() -> None:
    """Garbage, and the memory of what was given back used again."""
    junk = [BIG + i for i in range(50)]
    assert len(junk) == 50


def set_g(x: int) -> None:
    global g, maybe, pair
    g = V(x)
    maybe = None
    pair = (V(x), V(x))
    churn()


def new(x: int) -> int:
    """An int that nothing else holds, a big one being an object."""
    return x * 3 // 3


def reset(x: int) -> None:
    global g, maybe, pair
    g = V(new(x))
    maybe = V(new(x))
    pair = (V(new(x)), V(x + 1))


def f(v: V) -> int:
    a = v.x
    set_g(77)
    return a * 1000 + v.x


def two(a: V, b: V) -> int:
    set_g(78)
    return a.x * 1000 + b.x


def get() -> V:
    set_g(79)
    return V(5)


def again(v: V, n: int) -> int:
    set_g(n)
    return v.x if n == 0 else again(g, n - 1) * 10 + v.x


def moved(p: geo.P) -> int:
    geo.move(9)
    return p.x


def deep(v: V) -> int:
    """A parameter passed on: what the caller gave."""
    return f(v) + v.go() + v.x


def choose(b: bool) -> int:
    return f(g if b else pair[1])


def gen(v: V) -> Iterator[int]:
    yield v.x
    set_g(90)
    yield v.x


def closures(x: int) -> None:
    v = V(new(x))

    def put() -> None:
        nonlocal v
        v = V(x + 5)
        churn()

    def take(w: V) -> int:
        put()
        return w.x

    print(v.put(put), v.x)
    v = V(new(x))
    print(take(v), v.x)
    held: Callable[[V], int] = take
    v = V(new(x))
    print(held(v), v.x)


def one(x: int) -> None:
    reset(x)
    print(f(g), g.x)
    reset(x)
    print(g.go(), g.x)
    reset(x)
    print(two(get(), g))
    reset(x)
    print(two(g, get()))
    reset(x)
    print(two(g, g), g + g)
    reset(x)
    print(g + g)
    reset(x)
    print(g < g, g < V(x + 1))
    reset(x)
    print(len(g) if x < 10 else 0)
    reset(x)
    print(bool(g), x in g, g[1])
    reset(x)
    print(g(1))
    reset(x)
    print(list(g.each()), list(gen(g)))
    reset(x)
    print(again(g, 3))
    reset(x)
    print(f(pair[0]), f(pair[1]))
    reset(x)
    print(deep(g), choose(True))
    reset(x)
    print(choose(False), Made(g).x)
    takers: list[Base] = [Base(), Below()]
    for t in takers:
        reset(x)
        print(t.take(g))
    fs: list[Callable[[V], int]] = [f, lambda v: v.go() + v.x]
    for h in fs:
        reset(x)
        print(h(g))

    print(H(x).nested(H(x).w))
    o = H(x)
    print(o.go(o.v), o.v.x)
    o = H(x)
    if o.o is not None:
        print(o.go(o.o))
    o = H(x)
    if o.o is not None:
        print(o.o.on(o))
    o = H(x)
    print(o.v.on(o), o.go(o.w.v))
    o = H(x)
    print(o.nested(o.w))
    o = H(x)
    print(o.w.v.on(o))
    o = H(x)
    print(o.go(o.t[0]), o.t[0].on(o))
    xs = [V(new(x)), V(x + 1)]

    def grow(v: V) -> int:
        for i in range(100):
            xs.append(V(i))
        xs[0] = V(99)
        churn()
        return v.x

    print(grow(xs[0]), len(xs), xs[0].x)
    d = {"a": V(new(x))}

    def drop(v: V) -> int:
        d.clear()
        churn()
        return v.x

    print(drop(d["a"]), len(d))


def texts(x: int) -> None:
    global shown
    shown = Shown(new(x))
    print(shown)
    shown = Shown(new(x))
    # (not twice in one f-string: with threads the second would be read before the first is shown: docs/differences.md)
    print(f"{shown}", f"{shown}", str(shown), repr(shown))
    shown = Shown(new(x))
    print(shown, shown)
    shown = Shown(new(x))
    print([shown, shown], (shown, 1))
    shown = Shown(new(x))
    print(shown == shown, shown == Shown(x), shown != shown)
    shown = Shown(new(x))
    print(hash(shown) == x, {shown: 1}[Shown(x)] if x < 0 else 0)


class NT(NamedTuple):
    x: int
    y: int

    def go(self) -> int:
        set_nt(5)
        return self.x


class Kept:
    def __init__(self, v: V) -> None:
        set_g(91)
        self.x = v.x


class KeptBelow(Kept):
    def __init__(self) -> None:
        super().__init__(g)


@dataclass(frozen=True)
class Lists:
    x: int

    def __repr__(self) -> str:
        if len(many) < 50:
            for i in range(200):
                many.append(Lists(i))
            many[0] = Lists(3)
            churn()
        return f"L{self.x}"

    def __eq__(self, o: object) -> bool:
        many.append(Lists(1))
        many[0] = Lists(new(8))
        churn()
        return isinstance(o, Lists) and self.x == o.x


T = TypeVar("T")
nt = NT(1, 2)
many: list[Lists] = []


def set_nt(x: int) -> None:
    global nt
    nt = NT(x, x)
    churn()


def by_nt(n: NT) -> int:
    set_nt(6)
    a, b = n
    return a * 10 + b


def same(v: T, x: int) -> T:
    set_g(x)
    return v


def more(x: int) -> None:
    global nt, many
    nt = NT(new(x), 2)
    print(nt.go(), nt.x)
    nt = NT(new(x), 2)
    print(by_nt(nt), nt.x)
    reset(x)
    print(KeptBelow().x, g.x)
    reset(x)
    print(same(g, 4).x, g.x)
    reset(x)
    print(same(pair, 4)[0].x)
    many = [Lists(new(x))]
    print(many[0], len(many))
    many = [Lists(new(x))]
    print(many[0] == Lists(x), many[0].x)
    many = [Lists(new(x))]
    print(many[0] == many[0], many[0].x)
    xs = [V(new(x)), V(2)]
    for v in xs:
        xs[0] = V(7)
        xs[1] = V(8)
        churn()
        print(v.x, end=" ")
    print()
    reset(x)
    v = g
    set_g(3)
    print(v.x)
    reset(x)
    while f(g) > 0:
        break
    print([v.go() for v in [g, g]], [f(w) for w in [g, g]])


def main() -> None:
    for x in (1, BIG):
        one(x)
        closures(x)
        texts(x)
        more(x)
    print(moved(geo.origin), geo.origin.x)


if __name__ == "__main__":
    main()
