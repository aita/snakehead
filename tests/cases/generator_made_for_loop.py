# A generator made for the loop is closed as the loop is left, through a function that returns it too, and one out of a list or a dict is not.
from collections.abc import Callable, Iterator
from functools import cache


def gen(n: int) -> Iterator[int]:
    try:
        for i in range(n):
            yield i
    finally:
        print("closed", n)


def plain(n: int) -> Iterator[int]:
    return gen(n)


def primed(n: int) -> Iterator[int]:
    g = gen(n)
    next(g)
    return g


def mapped(n: int) -> Iterator[int]:
    return map(lambda x: x + 1, gen(n))


class A:
    def items(self) -> Iterator[int]:
        return gen(3)


class B(A):
    def items(self) -> Iterator[int]:
        return plain(4)


def first(xs: Iterator[int]) -> int:
    for x in xs:
        return x
    return -1


def leave(which: int) -> None:
    if which == 0:
        for x in plain(5):
            break
    elif which == 1:
        for x in primed(5):
            break
    elif which == 2:
        for x in mapped(5):
            break
    elif which == 3:
        a: A = B()
        for x in a.items():
            break
    elif which == 4:
        def local() -> Iterator[int]:
            try:
                yield 1
                yield 2
            finally:
                print("local closed")
        for x in local():
            break
    elif which == 5:
        for x in (gen(2) if which == 5 else gen(3)):
            break
    print("left", which)


for i in range(6):
    leave(i)

held = [gen(6), gen(7)]
for x in held[0]:
    break
print(list(held[0]))
d = {"a": gen(8)}
for x in d["a"]:
    break
print(list(d["a"]))
