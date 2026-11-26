# error: 10:26: isinstance() with a TypedDict is not allowed
from typing import TypedDict


class Movie(TypedDict):
    title: str


def f(m: Movie) -> bool:
    return isinstance(m, Movie)
