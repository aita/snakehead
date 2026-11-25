# error: 9:16: missing key "title" for TypedDict Movie
from typing import NotRequired, TypedDict

class Movie(TypedDict):
    title: str
    year: NotRequired[int]

def main() -> None:
    m: Movie = {"year": 1}
    print(m)
