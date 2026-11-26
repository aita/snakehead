# error: 10:20: hasattr() of a TypedDict: it is a dict at run time, and its keys are not attributes
from typing import TypedDict


class Movie(TypedDict):
    title: str


def f(m: Movie) -> bool:
    return hasattr(m, "title")
