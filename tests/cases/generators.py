"""Generators as switch-based state machines: yield inside for, while and if,
several yields in one generator, locals kept across yields as fields."""
from collections.abc import Iterator


def squares(n: int) -> Iterator[int]:
    for i in range(n):
        yield i * i


def collatz(n: int) -> Iterator[int]:
    while n != 1:
        yield n
        if n % 2 == 0:
            n = n // 2
        else:
            n = 3 * n + 1
    yield 1


def framed(n: int) -> Iterator[int]:
    yield -1
    for i in range(n):
        if i % 2 == 1:
            continue
        yield i
    yield -2


def main() -> None:
    total = 0
    for s in squares(5):
        total += s
    print("squares", total)
    for c in collatz(6):
        print("collatz", c)
    for f in framed(5):
        print("framed", f)


if __name__ == "__main__":
    main()
