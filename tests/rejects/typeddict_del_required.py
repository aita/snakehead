# error: 10:11: the key "title" of Movie is required: it cannot be deleted
from typing import NotRequired, TypedDict

class Movie(TypedDict):
    title: str
    year: NotRequired[int]

def main() -> None:
    m: Movie = {"title": "x"}
    del m["title"]
