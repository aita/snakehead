"""StopIteration.value (C6, SPEC.md 4.2): the first argument, or None; next() of a generator
that returns a value raises StopIteration(value), and None or a later next() one with no value."""
from typing import Any, Generator, Iterator


def counted(n: int) -> Generator[int, None, int]:
    for i in range(n):
        yield i
    return n * 10


def named() -> Generator[int, None, str]:
    yield 1
    return "done"


def plain() -> Iterator[int]:
    yield 1


def show(v: Any) -> str:
    if v is None:
        return "None"
    if isinstance(v, int):
        return f"int {v}"
    if isinstance(v, str):
        return f"str {v}"
    return "other"


def drain(g: Iterator[int]) -> None:
    while True:
        try:
            next(g)
        except StopIteration as e:
            print(show(e.value), len(e.args))
            break


def main() -> None:
    try:
        raise StopIteration(5)
    except StopIteration as e:
        print(show(e.value), len(e.args))
    try:
        raise StopIteration
    except StopIteration as e:
        print(show(e.value))
    try:
        raise StopIteration("a", "b")
    except StopIteration as e:
        print(show(e.value), len(e.args))
    g = counted(2)
    drain(g)
    try:
        next(g)
    except StopIteration as e:
        print("again", show(e.value))
    drain(named())
    drain(plain())
    h = counted(0)
    try:
        next(h)
    except StopIteration as e:
        print("empty", show(e.value))
    k = counted(1)
    print(next(k))
    try:
        k.send(None)
    except StopIteration as e:
        print("send", show(e.value))


main()
