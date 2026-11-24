"""Forms the final bug hunt found rejected though mypy takes them, accepted since by the
decision; each a small function."""
from dataclasses import dataclass


@dataclass
class Leaf:
    v: int


class Oops(Exception):
    pass


def step(fail: bool) -> int:
    if fail:
        raise Oops()
    return 1


class Box:
    def __init__(self) -> None:
        self.kids: list[int] | None = None
        self.val: int | str | None = None
        self.leaf: Leaf | None = None

    def reset(self) -> None:
        self.kids = None

    def fill(self, n: int) -> int:
        # an assignment to a field narrows it, here on both ways out of the if
        if self.kids is None:
            self.kids = []
        else:
            self.kids.append(-1)
        for i in range(n):
            self.kids.append(i)
        return len(self.kids)

    def pick(self, s: bool) -> str:
        # to the union's member assigned
        if s:
            self.val = "s"
            return self.val + "!"
        self.val = 3
        return str(self.val + 1)

    def refill(self) -> int:
        # a call between the assignment and a read may change the field: the read checks it
        self.leaf = Leaf(5)
        self.reset()
        return self.leaf.v

    def guarded(self, fail: bool) -> int:
        try:
            self.leaf = Leaf(4)
            n = self.leaf.v + step(fail)
        except Oops:
            n = -1
        return n


def link(a: Box, b: Box) -> int:
    # a field of a local; one of another object with the same name ends it (they may be one)
    a.leaf = Leaf(1)
    x = a.leaf.v
    b.leaf = Leaf(2)
    return x * 10 + b.leaf.v


def tested_again(b: Box, n: int | None, u: int | str | None) -> str:
    # a value narrowed already may be tested again
    b.leaf = Leaf(3)
    s = "set" if b.leaf is not None else "unset"
    if n is not None and u is not None and isinstance(u, int):
        if n is None or u is None:
            return "never"
        return s + str(n + u)
    return s


def assigned_fields() -> None:
    b = Box()
    print(b.fill(3), b.fill(2), b.kids)
    print(b.pick(True), b.pick(False), b.val)
    print(b.refill(), b.guarded(False), b.guarded(True))
    print(link(b, Box()), link(b, b))
    print(tested_again(b, 1, 2), tested_again(b, None, "x"))


def sorted_without_key() -> None:
    # without key=, as with key=lambda k: k: tuples of ints, strs and bools in CPython's order
    xs = [(3, "c"), (1, "b"), (1, "a"), (2, "z"), (1, "B"), (-4, "é")]
    print(sorted(xs))
    print(sorted(xs, reverse=True))
    print(min(xs), max(xs))
    xs.sort()
    print(xs)
    xs.sort(reverse=True)
    print(xs)
    flags = [(True, 2), (False, 3), (True, 1)]
    flags.sort()
    print(flags, sorted([(b, n) for n, b in flags]))
    print(sorted([(n % 3, n) for n in range(7)], key=lambda k: k), sorted([(n % 3, n) for n in range(7)]))
    print(sorted([True, False, True]), min([True, False]))
    empty: list[tuple[int, str]] = []
    print(sorted(empty), max(empty, default=(0, "none")))


@dataclass
class Tree:
    v: int
    parent: "Tree | None" = None


@dataclass
class Pair:
    left: Tree | None
    right: "Pair | None"
    kids: list[Tree | None]


class Named:
    def __init__(self, n: str) -> None:
        self.n = n

    def __repr__(self) -> str:
        return "Named(" + self.n + ")"


@dataclass
class Holder:
    named: Named | None


def optional_fields_printed() -> None:
    # a dataclass with a `T | None` field, and such a value itself: None or the object's repr
    a = Tree(1)
    b = Tree(2, a)
    print(a)
    print(b)
    print(repr(b), str(b))
    print(f"{b} {b!r} {b.parent}")
    print(b.parent, a.parent, str(a.parent), repr(b.parent))
    p = Pair(a, Pair(None, None, [None, b]), [])
    print(p)
    print([a.parent, b.parent], p.kids)
    print(Holder(Named("x")), Holder(None))
    xs: list[Tree | None] = [None, a]
    print(xs, (a.parent, 3))


def pick(n: int) -> list[int]:
    return [n] if n else []


def table(n: int) -> dict[str, int]:
    return {} if n == 0 else {"n": n}


def nothing() -> list[str]:
    return []


def empty_branches() -> None:
    # an empty list, dict or set in one branch takes the other branch's type
    print(pick(3), pick(0))
    print(table(0), table(2), nothing())
    n = 4
    ys = [n] if n else []
    ys.append(5)
    zs = [] if len(ys) > 3 else [1.5]
    ws = set() if n > 9 else {"a"}
    ds = {"k": [1]} if n else dict()
    print(ys, zs, sorted(ws), ds)
    for k in range(3):
        row = [] if k == 0 else [str(k)] * k
        print(row, len(row))


def main() -> None:
    assigned_fields()
    sorted_without_key()
    optional_fields_printed()
    empty_branches()


if __name__ == "__main__":
    main()
