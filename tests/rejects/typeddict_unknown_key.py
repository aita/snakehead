# error: 10:13: TypedDict Movie has no key "rating"
from typing import NotRequired, TypedDict

class Movie(TypedDict):
    title: str
    year: NotRequired[int]

def main() -> None:
    m: Movie = {"title": "x"}
    print(m["rating"])
