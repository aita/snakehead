"""Nested functions with defaults computed when their def runs, and calls of them with keyword
arguments out of the parameters' order (evaluated as written)."""

from collections.abc import Callable


def trace(label: str, n: int) -> int:
    print("  eval", label)
    return n


def computed_defaults(xs: list[int]) -> int:
    n = len(xs)

    def g(k: int, m: int = n * 10) -> int:
        return k + m

    n = 100   # the default was computed already
    return g(1) + g(2, 3)


def defaults_per_def() -> list[int]:
    out: list[int] = []
    for i in range(3):
        def scaled(x: int, by: int = i + 1) -> int:
            return x * by
        out.append(scaled(10))
    return out


def default_read_in_closure(base: int) -> Callable[[], int]:
    def add(k: int, extra: int = base * 2) -> int:
        return k + extra

    def later() -> int:
        return add(1)

    return later


def keywords_in_order_written() -> int:
    def three(a: int, b: int, c: int = 0) -> int:
        return a * 100 + b * 10 + c

    x = three(c=trace("c", 3), a=trace("a", 1), b=trace("b", 2))
    y = three(b=trace("b", 5), a=trace("a", 4))
    return x + y


def main() -> None:
    print(computed_defaults([1, 2, 3]))
    print(defaults_per_def())
    print(default_read_in_closure(7)())
    print(keywords_in_order_written())


if __name__ == "__main__":
    main()
