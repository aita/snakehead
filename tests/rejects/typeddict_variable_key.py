# error: 9:14: a TypedDict's key must be a str literal
from typing import NotRequired, TypedDict

class Movie(TypedDict):
    title: str
    year: NotRequired[int]

def get(m: Movie, k: str) -> str:
    return m[k]

def main() -> None:
    print(get({"title": "x"}, "title"))
