# SPDX-License-Identifier: MIT
# Instances of generic Protocols among a Protocol's bases, in one another, behind an alias, in fields, lists, dicts and Callables, and
# a Protocol that names itself
import enum
from collections.abc import Callable
from typing import Protocol, TypeAlias


class Color(enum.Enum):
    RED = 1
    BLUE = 2


class Source[T](Protocol):
    def get(self) -> T: ...


class Sink[T](Protocol):
    def put(self, x: T) -> None: ...


class Pipe[T](Source[T], Sink[T], Protocol):
    size: int


class IntPipe(Source[int], Protocol):
    def more(self) -> int: ...


class Node[T](Protocol):
    def value(self) -> T: ...

    def next(self) -> "Node[T] | None": ...


IntSource: TypeAlias = Source[int]


class Queue:
    def __init__(self) -> None:
        self.xs: list[int] = []
        self.size = 0

    def get(self) -> int:
        self.size -= 1
        return self.xs.pop()

    def put(self, x: int) -> None:
        self.size += 1
        self.xs.append(x)

    def more(self) -> int:
        return len(self.xs)


class Link:
    def __init__(self, v: str, rest: "Link | None" = None) -> None:
        self.v = v
        self.rest = rest

    def value(self) -> str:
        return self.v

    def next(self) -> "Node[str] | None":
        if self.rest is None:
            return None
        return self.rest


class Lists:
    def get(self) -> list[int]:
        return [1, 2]


class Colors:
    def get(self) -> Color:
        return Color.BLUE


class Deep:
    def get(self) -> Source[int]:
        q = Queue()
        q.put(8)
        return q


class Holder:
    def __init__(self, s: IntSource) -> None:
        self.s = s
        self.t: Source[list[int]] | None = None

    def both(self) -> int:
        return self.s.get() + (len(self.t.get()) if self.t is not None else 0)


class Maybe:
    def __init__(self, v: int | None) -> None:
        self.v = v

    def get(self) -> int | None:
        return self.v


def through(p: Pipe[int]) -> int:
    p.put(3)
    p.put(4)
    return p.get() * 10 + p.size


def two(p: IntPipe) -> int:
    return p.get() + p.more()


def joined(n: Node[str] | None) -> str:
    out = ""
    while n is not None:
        out += n.value()
        n = n.next()
    return out


def color(s: Source[Color]) -> str:
    return s.get().name


def deep(s: Source[Source[int]]) -> int:
    return s.get().get()


def maybe(s: Source[int | None]) -> str:
    v = s.get()
    return "none" if v is None else str(v + 1)


def apply(f: Callable[[Source[int]], int], s: Source[int]) -> int:
    return f(s)


def plus(s: Source[int]) -> int:
    return s.get() + 100


def main() -> None:
    q = Queue()
    q.put(1)
    print(through(q), two(q), q.size)
    print(joined(Link("a", Link("b", Link("c")))), color(Colors()), deep(Deep()), maybe(Maybe(None)), maybe(Maybe(4)))
    q.put(5)
    q.put(6)
    h = Holder(q)
    print(h.both())
    h.t = Lists()
    print(h.both())
    q.put(7)
    print(apply(plus, q))
    d: dict[str, Source[int]] = {"q": q}
    q.put(9)
    print(d["q"].get(), [s.get() for s in d.values()] if q.size else [])


main()
