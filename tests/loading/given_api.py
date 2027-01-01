# SPDX-License-Identifier: MIT
"""Typed functions and methods that take iterables of any kind (tests/loading_test.py): ../given_app.py, plugins/given_iterables.py."""
from collections.abc import Callable, Iterable, Iterator, Mapping, Sequence


def twice(xs: Iterable[int]) -> int:
    n = 0
    for x in xs:
        n += x
    for x in xs:
        n += 100 * x
    return n


def once(xs: Iterable[int]) -> int:
    return sum(xs)


def last(xs: Sequence[int]) -> int:
    return xs[-1]


def keys(d: Mapping[str, int]) -> str:
    return ",".join(f"{k}{v}" for k, v in d.items())


class K:
    def m(self, xs: Iterable[str], sep: str = "-") -> str:
        return sep.join(xs)

    def both(self, a: Sequence[int], b: Iterable[str]) -> str:
        return f"{len(a)} {','.join(b)}"


def opt(xs: Iterable[int] | None = None) -> int:
    return -1 if xs is None else sum(xs)


def first(xs: Iterable[int]) -> int:
    for x in xs:
        return x
    return -1


def pairs(xs: Iterable[tuple[str, int]]) -> int:
    return sum(n for _, n in xs)


class Below(K):
    def m(self, xs: Iterable[str], sep: str = "-") -> str:
        return "below " + super().m(xs, sep)


def scaled(xs: Iterator[int]) -> int:
    return sum(x + 1 for x in xs)


def generated(n: int) -> Iterator[int]:
    for i in range(n):
        yield i


class Meter:
    def __init__(self) -> None:
        self.n = 0.0

    def feed(self, xs: Iterator[float]) -> None:
        for x in xs:
            self.n += x


class Sink:
    def write_all(self, xs: Iterable[str]) -> int:
        n = 0
        for x in xs:
            n += len(x)
        return n

    def pick(self, xs: Sequence[int]) -> int:
        return xs[0]


def letters() -> Iterator[str]:
    yield "a"
    yield "b"


def use(s: Sink) -> None:
    print(s.write_all(["ab", "c"]), s.write_all(("ab", "c")), s.write_all(letters()))
    print(s.pick([5, 6]), s.pick((7, 8)))


def head[T](xs: list[T]) -> T:
    return xs[0]


def pair[A, B](a: A, b: B) -> tuple[B, A]:
    return (b, a)


def apply[T, R](f: Callable[[T], R], xs: list[T]) -> list[R]:
    return [f(x) for x in xs]


def unique[T](xs: list[T]) -> list[T]:
    out: list[T] = []
    for x in xs:
        if x not in out:
            out.append(x)
    return out


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v

    def get(self) -> T:
        return self.v
