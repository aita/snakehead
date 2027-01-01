# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An iterator of any kind given where a hint says Iterator[Any]: walked as it is taken, both sides see how far it is.
from typing import Any, Iterator


def total(it: Iterator[Any]) -> int:
    n = 0
    for x in it:
        n += x
    return n


def first(it: Iterator[Any]) -> Any:
    return next(it)


def gen():
    yield 1
    yield "a"


print(total(iter([1])))
print(total(iter([1, 2])), first(iter("ab")), first(iter((1, "x"))))
a = iter([1, 2, 3])
print(first(a), first(a), next(a))
print(first(gen()))
print(
    first(reversed([1, 2])),
    first(iter({1: 2})),
    first(map(str, [1])),
    first(zip([1], "a")),
)


def some(it: Iterator[Any] | None = None) -> int:
    return 0 if it is None else len(list(it))


class Reader:
    def __init__(self, lines: Iterator[Any]) -> None:
        self.lines = lines

    def line(self) -> Any:
        return next(self.lines, "end")


def ints():
    for i in range(3):
        print("made", i)
        yield i


g = ints()
r = Reader(g)
print(r.line(), next(g), r.line(), r.line(), r.line())
print(some(iter([1, 2])), some())
b = iter([1, 2, 3, 4])
for x in b:
    print(x, first(b))
print(first(b) if False else list(b))
try:
    first(iter([0][:0]))
except StopIteration:
    print("stop")


def back(it: Iterator[Any]) -> Iterator[Any]:
    return it


c = iter("xyz")
print(next(back(c)), next(c), list(back(c)))


def first_or(it: Iterator[Any]) -> Any:
    try:
        return next(it)
    except StopIteration:
        return "none"


def two(it: Iterator[Any] | None) -> int:
    if it is None:
        return -1
    n = 0
    for _ in it:
        n += 1
    return n


class Up:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return self

    def __next__(self):
        if self.n > 4:
            raise StopIteration
        self.n += 1
        return self.n


def bad():
    yield 1
    1 // 0


u = Up(1)
print(first_or(u), u.n, two(u), u.n, first_or(u))
print(two(None), two(iter([])), two(iter({1, 2})))
b = bad()
print(first_or(b))
try:
    first_or(b)
except ZeroDivisionError as e:
    print(e)
print(first_or(b))
xs = [iter([1, 2]), iter("ab"), None, enumerate([5, 6, 7])]
print([two(x) for x in xs])
print([first_or(x) for x in [iter([1, 2]), iter("ab"), zip([1], [2])]])
k = iter(range(5))
print([first_or(k) for _ in range(6)])
