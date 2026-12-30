# error: 13:7: ReadOnly TypedDict key "members" of Band is mutated
from typing import NotRequired, ReadOnly, TypedDict


class Band(TypedDict):
    name: str
    members: ReadOnly[list[str]]
    year: NotRequired[ReadOnly[int]]


def f(b: Band) -> None:
    b["name"] = "x"
    b["members"] = []
