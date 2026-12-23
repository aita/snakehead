"""The special methods of the program's classes that operations call: o[k], len(o), in, for, truth,
< and the operators, with their in-place forms."""

from collections.abc import Iterator


class Bag:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def __len__(self) -> int:
        return len(self.xs)

    def __getitem__(self, i: int) -> int:
        print("get", i)
        return self.xs[i]

    def __setitem__(self, i: int, v: int) -> None:
        print("set", i, v)
        self.xs[i] = v

    def __delitem__(self, i: int) -> None:
        del self.xs[i]

    def __contains__(self, x: int) -> bool:
        return x in self.xs

    def __iter__(self) -> Iterator[int]:
        for x in self.xs:
            yield x

    def __reversed__(self) -> Iterator[int]:
        return reversed(self.xs)

    def __add__(self, other: "Bag") -> "Bag":
        return Bag(self.xs + other.xs)

    def __and__(self, other: "Bag") -> "Bag":
        return Bag([x for x in self.xs if x in other])

    def __iadd__(self, other: "Bag") -> "Bag":
        self.xs += other.xs
        return self

    def __lt__(self, other: "Bag") -> bool:
        return self.xs < other.xs


class Flag:
    def __init__(self, on: bool) -> None:
        self.on = on

    def __bool__(self) -> bool:
        return self.on


class Holder:
    def __init__(self) -> None:
        self.bag = Bag([1])


class Neg:
    def __len__(self) -> int:
        return -1


def key(i: int) -> int:
    print("key", i)
    return i


def val(i: int) -> int:
    print("val", i)
    return i


def bag(b: Bag) -> Bag:
    print("bag")
    return b


def maybe(b: Bag | None) -> str:
    if b:
        return f"some {len(b)}"
    if not b:
        return "none or empty"
    return "?"


def main() -> None:
    b = Bag([3, 1, 2])
    print(len(b), b[0], b[-1], 1 in b, 7 in b, 7 not in b)
    b[1] = 10
    bag(b)[key(2)] = val(5)
    b[0] += 4
    bag(b)[key(0)] *= val(3)
    del b[1]
    for x in b:
        print(x)
    print(list(b), sorted(b), sum(b), list(reversed(b)), [x * 2 for x in b])
    print(list(map(str, b)), list(zip(b, b)), any(x > 3 for x in b), max(b))
    for i, x in enumerate(b):
        print(i, x)
    c = b + Bag([1])
    d = c
    c += Bag([9])
    print(list(c), list(d), c is d, list(c & Bag([9, 1])), b < c, c < b)
    h = Holder()
    h.bag += Bag([4])
    print(list(h.bag))
    print(maybe(None), maybe(Bag([])), maybe(b))
    print(bool(Bag([])), bool(b), not b, bool(Flag(True)), "x" if Flag(False) else "y")
    while c:
        del c[0]
    print(len(c))
    e = iter(b)
    print(next(e))
    try:
        print(len(Neg()))
    except ValueError as err:
        print("ValueError", err)


main()
