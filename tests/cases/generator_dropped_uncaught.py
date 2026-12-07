"""An uncaught exception ends the program (G1): its report is written first, then the
generators still suspended inside a try/finally or a with are closed, as CPython closes them once
the traceback lets go of main's frame; then a global one. A finally that saves an object in a
global list (resurrecting it) and a later close that reads it."""
from collections.abc import Iterator


class Box:
    def __init__(self, value: int) -> None:
        self.value = value


def keeper(n: int) -> Iterator[int]:
    box = Box(n)
    try:
        yield box.value
    finally:
        saved.append(box)
        print("saved", box.value)


def reader(sink: list[Box]) -> Iterator[int]:
    try:
        yield 0
    finally:
        print("reader sees", len(sink), sink[0].value if sink else -1)


saved: list[Box] = []
later = reader(saved)


def main() -> None:
    print(next(later))
    k = keeper(41)
    print(next(k))
    j = keeper(42)
    print(next(j))
    raise KeyError("the end")


if __name__ == "__main__":
    main()
