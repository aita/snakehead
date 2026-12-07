"""An operation's error (not a raise) inside the finally of a generator dropped while suspended
(G1): CPython reports it as ignored ("Exception ignored while closing generator ...") when
it closes the generator, and so does Snakehead when the program ends (5.2 A8), then goes on
closing the others. Two errors of the runtime's own checks: an index past the end and a division
by zero."""
from collections.abc import Iterator


def indexing(xs: list[int]) -> Iterator[int]:
    try:
        yield xs[0]
    finally:
        print("indexing finally")
        print(xs[3])
        print("never")


def dividing(d: int) -> Iterator[int]:
    try:
        yield d
    finally:
        print("dividing finally")
        print(10 // d)
        print("never")


def calm(name: str) -> Iterator[int]:
    try:
        yield 1
    finally:
        print("calm finally", name)


def main() -> None:
    a = calm("first")
    print(next(a))
    d = dividing(0)
    print(next(d))
    c = calm("between")
    print(next(c))
    i = indexing([1, 2])
    print(next(i))
    print("main ends")


if __name__ == "__main__":
    main()
