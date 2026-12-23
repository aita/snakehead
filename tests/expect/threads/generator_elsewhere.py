# expect: RuntimeError: generator 'count' was made on another thread
# expect-line: 31
"""A generator is bound to the thread that made it (SPEC.md 5.3), also once that thread ended."""
from collections.abc import Iterator
from threading import Thread


def count(n: int) -> Iterator[int]:
    for i in range(n):
        yield i


class Box:
    def __init__(self) -> None:
        self.held: Iterator[int] | None = None


def make(b: Box) -> None:
    b.held = count(5)


def main() -> None:
    b = Box()
    t = Thread(target=make, args=(b,))
    t.start()
    t.join()
    held = b.held
    if held is None:
        return
    print("held")
    print(next(held))


if __name__ == "__main__":
    main()
