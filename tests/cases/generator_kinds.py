"""More kinds of generators: next(g, None) of a generator of ints (an `int | None`), and
next(g, default) with a default of another type; yield from a generator of a subclass and of
members of the union this generator yields (each value converted as it is handed on, a send()
and a close() passed on as before), and of one sent a base class of what this one is sent."""
from collections.abc import Generator, Iterator


def count(n: int) -> Iterator[int]:
    for i in range(n):
        yield i


def words() -> Iterator[str]:
    yield "one"


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name

    def sound(self) -> str:
        return "..."


class Dog(Animal):
    def sound(self) -> str:
        return "woof"


def dogs() -> Generator[Dog, None, int]:
    yield Dog("rex")
    yield Dog("fido")
    return 2


def animals() -> Iterator[Animal]:
    yield Animal("cat")
    n = yield from dogs()
    print("dogs", n)


def mixed() -> Iterator[int | str]:
    yield from count(2)
    yield from words()
    yield "end"


def maybe() -> Iterator[int | str | None]:
    yield None
    yield from mixed()


def stubborn() -> Iterator[Dog]:
    try:
        yield Dog("a")
        yield Dog("b")
    finally:
        print("stubborn closed")


def wrapper() -> Generator[Animal, None, None]:
    yield from stubborn()


def greeter() -> Generator[str, Animal, None]:
    a = yield "ready"
    while True:
        if a is None:   # (what the yield gives is an Animal | None)
            raise TypeError("sent nothing")
        a = yield a.name + " says " + a.sound()


def dog_greeter() -> Generator[str, Dog, None]:
    # what this one is sent (a Dog) goes on to one sent Animals
    yield from greeter()


def main() -> None:
    g = count(2)
    a = next(g, None)
    b = next(g, None)
    c = next(g, None)
    print(a, b, c)
    if a is not None:
        print("first", a + 1)
    if c is None:
        print("finished")
    w = words()
    print(next(w, 0), next(w, 0))
    for an in animals():
        print(an.name, an.sound())
    for m in mixed():
        print("mixed", m)
    for v in maybe():
        print("maybe", v)
    dg = dog_greeter()
    print(next(dg))
    print(dg.send(Dog("rex")))
    print(dg.send(Dog("max")))
    wr = wrapper()
    print(next(wr).name)
    wr.close()
    print("closed")


if __name__ == "__main__":
    main()
