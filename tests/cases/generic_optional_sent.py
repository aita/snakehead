# What send() gives a generator, a `T | None`: of a function, and of a type parameter bound to a str and to a function.
from collections.abc import Callable, Generator


def inc(n: int) -> int:
    return n + 1


def apply(n: int) -> Generator[int, Callable[[int], int] | None, None]:
    while n < 100:
        f = yield n
        if f is None:
            n += 5
        else:
            n = f(n)


def must() -> Generator[int, Callable[[int], int], None]:
    f = yield 0
    yield f(1)


def echo[T](first: T) -> Generator[T | None, T | None, None]:
    x: T | None = first
    while True:
        y = yield x
        x = y
        if y is None:
            return


g = apply(1)
print(next(g), g.send(inc), next(g), g.send(None))
m = must()
print(next(m), m.send(inc))
e = echo("a")
print(next(e), e.send("b"))
k = echo(inc)
v = next(k)
print(v(3) if v is not None else None)
