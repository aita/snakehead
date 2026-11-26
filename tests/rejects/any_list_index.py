# error: 6:12: list[Any].index() is not supported
from typing import Any


def f(xs: list[Any]) -> int:
    return xs.index(1)


def main() -> None:
    print(f([1]))


if __name__ == "__main__":
    main()
