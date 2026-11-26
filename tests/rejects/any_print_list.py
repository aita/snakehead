# error: 6:11: printing a list[Any] is not supported: its Any values must be narrowed
from typing import Any


def f(xs: list[Any]) -> None:
    print(xs)


def main() -> None:
    f([1])


if __name__ == "__main__":
    main()
