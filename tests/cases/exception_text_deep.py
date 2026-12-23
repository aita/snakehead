"""The text of exceptions held in one another's args, whole however deep, and RecursionError past the
limit."""

from typing import Any


def nest(k: int) -> ValueError:
    e = ValueError("x")
    for _ in range(k):
        e = ValueError(e)
    return e


def nd(k: int) -> ValueError:
    e = ValueError("x")
    for _ in range(k):
        d: dict[str, Any] = {"a": e}
        e = ValueError(d, 2)
    return e


for k in [10, 150, 400, 900, 1300]:
    a, b = nest(k), nd(min(k, 600))
    try:
        print(k, len(repr(a)), len(str(a)))
        print(len(repr(b)), len(str(b)))
    except RecursionError as r:
        print(k, "rec")
for k in [60000]:
    for w in range(2):
        try:
            if w == 0:
                print(len(repr(nest(k))))
            else:
                print(len(repr(nd(k))))
        except RecursionError:
            print("rec")
