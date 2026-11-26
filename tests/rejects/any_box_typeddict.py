# error: 10:14: Movie where Any is expected: Movie is a TypedDict
from typing import Any, TypedDict


class Movie(TypedDict):
    title: str


def keep(m: Movie) -> bool:
    x: Any = m
    return x is None


def main() -> None:
    print(keep({"title": "x"}))


if __name__ == "__main__":
    main()
