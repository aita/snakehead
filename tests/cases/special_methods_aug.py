"""`x op= v` through the special methods: what is read once, before v runs; a class with and
without the in-place method; items and fields of such classes; and the truth of a `T | None`
that no test narrows (a global, a property, a call)."""

from collections import Counter, deque


class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def __add__(self, other: "V") -> "V":
        return V(self.n + other.n)

    def __neg__(self) -> "V":
        return V(-self.n)

    def __pos__(self) -> "V":
        return V(abs(self.n))

    def __invert__(self) -> "V":
        return V(~self.n)


class Bag:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def __len__(self) -> int:
        return len(self.xs)

    def __getitem__(self, i: int) -> int:
        return self.xs[i]

    def __setitem__(self, i: int, v: int) -> None:
        self.xs[i] = v

    def __iadd__(self, other: list[int]) -> "Bag":
        self.xs += other
        return self


class Holder:
    def __init__(self) -> None:
        self.v = V(1)
        self.c = Counter("ab")
        self.bag = Bag([1])
        self.maybe: Bag | None = Bag([1, 2])

    @property
    def p(self) -> Counter[str]:
        print("p")
        return self.c

    @property
    def opt(self) -> Bag | None:
        print("opt")
        return self.maybe


class Outer:
    def __init__(self) -> None:
        self.h = Holder()


i = 0
g: Bag | None = Bag([1])
q: deque[int] | None = deque([1])


def bump() -> int:
    global i
    i += 1
    return 1


def swap(h: Holder) -> int:
    h.c = Counter()
    return 5


def replace(h: Holder) -> list[int]:
    h.bag = Bag([100])
    return [7]


def drop() -> None:
    global g, q
    g = None
    q = None


def truth() -> str:
    a = "g" if g else "no g"
    if q:
        a += " q"
    if not g:
        a += " not g"
    return a


def get(b: Bag | None) -> Bag | None:
    print("get")
    return b


def once() -> None:
    global i
    h = Holder()
    old = h.c
    h.c["a"] += swap(h)
    print(old, h.c)
    b = Bag([0, 0, 0])
    b[i] += bump()
    print(b.xs, i)
    h.p["z"] += 1
    print(h.c)
    bag = h.bag
    h.bag += replace(h)
    print(bag.xs, h.bag.xs, bag is h.bag)


def plain() -> None:
    a = V(1)
    b = a
    a += V(2)
    print(a.n, b.n, (-a).n, (+V(-4)).n, (~a).n)
    o = Outer()
    o.h.v += V(4)
    o.h.bag += [2]
    print(o.h.v.n, o.h.bag.xs)
    vs = [V(1), V(2)]
    vs[-1] += V(10)
    ds = {"a": V(1)}
    ds["a"] += V(5)
    print([v.n for v in vs], ds["a"].n)
    d = deque([1])
    m = [d]
    m[0] += deque([3])
    k = {"x": d}
    k["x"] += [4]
    print(d, m[0] is d, k["x"] is d)


def main() -> None:
    once()
    plain()
    print(truth())
    drop()
    print(truth())
    h = Holder()
    if h.opt:
        print("some")
    h.maybe = Bag([])
    print("some" if h.opt else "none", bool(get(Bag([1]))), bool(get(None)))
    n = 0
    while get(Bag([1, 1][n:])):
        n += 1
    print(n)
    if h.maybe is not None:
        h.maybe += [5]
        print(len(h.maybe))


main()
