# error: 10:16: a dict display with ** cannot build a TypedDict
from typing import TypedDict


class Movie(TypedDict):
    title: str


def main() -> None:
    m: Movie = {**{"title": "x"}}


if __name__ == "__main__":
    main()
