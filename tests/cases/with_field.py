"""A `with` on a field: its object is entered and left, also when the body stores another there."""
from types import TracebackType


class Gate:
    def __init__(self) -> None:
        self.n = 0

    def __enter__(self) -> bool:
        self.n += 1
        return True

    def __exit__(self, t: type[BaseException] | None, e: BaseException | None, tb: TracebackType | None) -> None:
        self.n -= 1


class Holder:
    def __init__(self, g: Gate) -> None:
        self.g = g

    def use(self) -> int:
        with self.g:
            first = self.g.n
            old = self.g
            self.g = Gate()
        return first * 10 + old.n + self.g.n


def main() -> None:
    g = Gate()
    h = Holder(g)
    print(h.use(), g.n)
    with h.g as entered:
        print(entered, h.g.n)
    print(h.g.n)


if __name__ == "__main__":
    main()
