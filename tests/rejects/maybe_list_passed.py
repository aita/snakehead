# error: 14:12: a list[str | Any] where a list[str] is expected
from typing import Any


def joined(xs: list[str]) -> str:
    return "".join(xs)


def main() -> None:
    a: str | Any = "x"
    xs = [a, "y"]
    ys: list[str] = [a, "y"]
    print(joined(ys))
    joined(xs)


if __name__ == "__main__":
    main()
