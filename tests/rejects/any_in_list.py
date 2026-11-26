# error: 6:17: `in` on a list[Any] is not supported
from typing import Any


def f(xs: list[Any]) -> bool:
    return 1 in xs


def main() -> None:
    print(f([1]))


if __name__ == "__main__":
    main()
