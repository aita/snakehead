"""The value of a yield is the generator's send type S, as mypy and ty type it.
A resumption with None where S cannot hold it (next(), a for loop,
send(None)) is a TypeError: in CPython at the operation the None does not support, in
Snakehead where the generator resumes (SPEC.md 7.4)."""
from collections.abc import Generator, Iterator


def running_total() -> Generator[int, int, None]:
    total = 0
    while True:
        x = yield total
        total += x


def adder() -> Generator[int, int, None]:
    t = 0
    while True:
        t += yield t


def maybe() -> Generator[str, str | None, None]:
    while True:
        x = yield "ready"
        if x is None:
            print("got None")
        else:
            print("got", x)


def plain() -> Iterator[int]:
    yield 1
    yield 2


def main() -> None:
    g = running_total()
    print(next(g))
    print(g.send(3), g.send(4))
    try:
        next(g)
    except TypeError:
        print("TypeError from next()")

    a = adder()
    print(next(a))
    print(a.send(5), a.send(6))
    try:
        next(a)
    except TypeError:
        print("TypeError from next() in t += yield t")

    try:
        for v in running_total():
            print("loop", v)
    except TypeError:
        print("TypeError from a for loop")

    m = maybe()
    print(next(m))
    print(m.send("a"))
    print(next(m))
    print(m.send(None))

    for v in plain():
        print("value", v)


main()
