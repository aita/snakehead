"""A yield from, a try and a with inside a generator's finally, run with an operation's error in flight and
after a normal end."""

from collections.abc import Iterator


class Log:
    def __init__(self, name: str) -> None:
        self.name = name

    def __enter__(self) -> None:
        print("enter", self.name)

    def __exit__(self, kind: object, e: BaseException | None, tb: object) -> None:
        print("exit", self.name, e)


def inner(n: int) -> Iterator[int]:
    try:
        yield n
        yield n + 1
    finally:
        print("inner ends")


def outer(xs: list[int], i: int) -> Iterator[int]:
    try:
        yield xs[i]
        yield 0
    finally:
        print("finally")
        try:
            yield from inner(10)
        except ValueError as e:
            print("caught", e)
        finally:
            print("nested finally")
        with Log("w"):
            yield 20
        print("finally ends")


def run(i: int) -> None:
    g = outer([1, 2], i)
    try:
        for v in g:
            print(v)
    except IndexError as e:
        print("IndexError", e)
    print("--")


def main() -> None:
    run(0)
    run(5)
    d = {"a": 1}
    g = outer([1], 0)
    print(next(g))
    try:
        print(d["b"])
    except KeyError as e:
        print("KeyError", e)
    for v in g:
        print(v)


main()
