# error: 12:11: ReadOnly TypedDict key "year" of Band is mutated
from typing import NotRequired, ReadOnly, TypedDict


class Band(TypedDict):
    name: str
    members: ReadOnly[list[str]]
    year: NotRequired[ReadOnly[int]]


def f(b: Band) -> None:
    del b["year"]
