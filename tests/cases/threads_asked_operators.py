# SPDX-License-Identifier: MIT
"""A loop that stores into a list by index, with an operation in it that gives the list to another thread: by the
program's own __eq__, __hash__ or __repr__, which a built-in calls, or by storing it into a shared dict,
set or list in place."""

from threading import Thread

STOP: list[bool] = [False]
SHARED: dict[str, list[int]] = {}
NESTED: list[dict[str, list[int]]] = [{}]
GIVEN: list[list[int]] = []


def grow() -> None:
    while not STOP[0]:
        for xs in (SHARED.get("k"), NESTED[0].get("k"), GIVEN[-1] if GIVEN else None):
            if xs is not None:
                xs.append(1)
                if len(xs) > 300:
                    del xs[8:]


class W:
    def __init__(self, n: int, xs: list[int], how: str) -> None:
        self.n = n
        self.xs = xs
        self.how = how

    def give(self, how: str) -> None:
        if how == self.how:
            GIVEN.append(self.xs)

    def __eq__(self, other: object) -> bool:
        self.give("eq")
        return isinstance(other, W) and self.n == other.n

    def __hash__(self) -> int:
        self.give("hash")
        return 7

    def __repr__(self) -> str:
        self.give("repr")
        return "W"


N = 6000


def contains(xs: list[int], ws: list[W], w: W) -> int:
    bad = 0
    for i in range(N):
        if i == 1000 and w in ws:
            bad += 1
        xs[0] = i
        if xs[0] != i:
            bad += 1
    return bad


def index(xs: list[int], ws: list[W], w: W) -> int:
    bad = 0
    for i in range(N):
        if i == 1000 and ws.count(w) == 9:
            bad += 1
        xs[0] = i
        if xs[0] != i:
            bad += 1
    return bad


def made_a_set(xs: list[int], ws: list[W]) -> int:
    bad = 0
    for i in range(N):
        if i == 1000 and len(set(ws)) == 9:
            bad += 1
        xs[0] = i
        if xs[0] != i:
            bad += 1
    return bad


def set_in_place(xs: list[int], s: set[W], t: set[W]) -> int:
    bad = 0
    for i in range(N):
        if i == 1000:
            s |= t
        xs[0] = i
        if xs[0] != i:
            bad += 1
    return bad


def as_text(xs: list[int], ws: list[W]) -> int:
    bad = 0
    for i in range(N):
        if i == 1000 and repr(ws) == "":
            bad += 1
        xs[0] = i
        if xs[0] != i:
            bad += 1
    return bad


def dict_in_place() -> int:
    xs = [0] * 8
    d = SHARED
    bad = 0
    for i in range(N):
        if i == 1000:
            d |= {"k": xs}
        xs[0] = i
        if xs[0] != i:
            bad += 1
    return bad


def dict_in_a_list() -> int:
    xs = [0] * 8
    ds = NESTED
    bad = 0
    for i in range(N):
        if i == 1000:
            ds[0] |= {"k": xs}
        xs[0] = i
        if xs[0] != i:
            bad += 1
    return bad


def list_in_place() -> int:
    xs = [0] * 8
    ls = GIVEN
    bad = 0
    for i in range(N):
        if i == 1000:
            ls += [xs]
        xs[0] = i
        if xs[0] != i:
            bad += 1
    return bad


def main() -> None:
    t = Thread(target=grow)
    t.start()
    for _ in range(3):
        for how in ("eq", "hash", "repr"):
            xs = [0] * 8
            w = W(1, xs, how)
            ws = [W(2, xs, how), W(3, xs, how)]
            if how == "eq":
                print(contains(xs, ws, w), end=" ")
                xs = [0] * 8
                print(index(xs, [W(2, xs, how)], W(1, xs, how)), end=" ")
            elif how == "hash":
                print(made_a_set(xs, ws), end=" ")
                xs = [0] * 8
                quiet = W(5, xs, "")
                print(set_in_place(xs, {quiet}, {W(6, xs, "eq")}), end=" ")
            else:
                print(as_text(xs, ws), end=" ")
        print(dict_in_place(), dict_in_a_list(), list_in_place())
    STOP[0] = True
    t.join()


main()
