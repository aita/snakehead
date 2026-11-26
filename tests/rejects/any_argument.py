# error: 10:14: an Any value where int is expected
from typing import Any


def g(n: int) -> int:
    return n


def f(x: Any) -> int:
    return g(x)


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
