# error: 11:14: expected list[Any], got list[int]: a container of Any holds boxes
from typing import Any


def f(xs: list[Any]) -> int:
    return len(xs)


def g() -> int:
    ys = [1, 2]
    return f(ys)


def main() -> None:
    print(g())


if __name__ == "__main__":
    main()
