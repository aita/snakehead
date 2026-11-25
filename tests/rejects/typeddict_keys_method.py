# error: 10:11: a TypedDict's keys() is not supported yet
from typing import NotRequired, TypedDict

class Movie(TypedDict):
    title: str
    year: NotRequired[int]

def main() -> None:
    m: Movie = {"title": "x"}
    print(m.keys())
