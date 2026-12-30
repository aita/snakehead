# SPDX-License-Identifier: MIT
"""min and max with a key that changes the list on the way: the list is walked an element at a time, in C++ and in the VM."""

def shrink(xs: list[int]) -> None:
    def key(x: int) -> int:
        if len(xs) > 2:
            xs.pop()
        return -x

    print(max(xs, key=key), xs)
    print(min(xs, key=key, default=7), xs)


def texts(ws: list[str]) -> None:
    def key(w: str) -> str:
        if len(ws) < 5:
            ws.append(w + "z")
        return w

    print(max(ws, key=key), ws)
    print(min(ws, key=lambda w: len(w)), ws)


def empty() -> None:
    xs: list[int] = []
    print(max(xs, key=lambda x: -x, default=3))
    try:
        print(min(xs, key=lambda x: -x))
    except ValueError as e:
        print(e)


def fails(xs: list[int]) -> None:
    def key(x: int) -> int:
        xs.append(x)
        if x == 2:
            raise KeyError("two")
        return x

    try:
        max(xs, key=key)
    except KeyError as e:
        print(e, xs)


shrink([5, 1, 4, 0, 9])
texts(["b", "a"])
empty()
fails([1, 2, 3])
