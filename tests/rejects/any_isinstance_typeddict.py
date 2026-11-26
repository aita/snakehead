# error: 10:22: isinstance() with a TypedDict is not allowed
from typing import Any, TypedDict


class Movie(TypedDict):
    title: str


def f(x: Any) -> str:
    if isinstance(x, Movie):
        return "movie"
    return "-"


def main() -> None:
    print(f(None))


if __name__ == "__main__":
    main()
