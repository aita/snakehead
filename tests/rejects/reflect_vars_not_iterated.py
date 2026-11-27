# error: 13:9: vars() is supported only as what a for loop iterates at once
"""R6: vars() gives the object's live __dict__ under CPython; compiled code makes a dict of
the fields, so only a loop iterating it at once is the same."""
from typing import Any


class P:
    def __init__(self) -> None:
        self.x = 1


def f(p: P) -> dict[str, Any]:
    d = vars(p)
    return d
