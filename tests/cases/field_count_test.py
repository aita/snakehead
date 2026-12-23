# SPDX-License-Identifier: MIT
"""A field counted by a constant and tested by the next statement, one operation in the C++: every
comparison, at the ends of the small ints and past them, in and out of loops that allocate."""
from __future__ import annotations

from collections.abc import Iterator


class Timer:
    def __init__(self, left: int) -> None:
        self.left = left
        self.log: list[str] = []


class Holder:
    def __init__(self, t: Timer) -> None:
        self.t = t


EDGE = 1 << 62


def tests(t: Timer) -> str:
    out = ""
    t.left -= 1
    if t.left < 5:
        out += "a"
    t.left += 1
    if t.left <= 5:
        out += "b"
    t.left -= 3
    if t.left > 5 and t.left != 9:
        out += "c"
    t.left += 3
    if t.left >= -5 or t.left == -7:
        out += "d"
    t.left -= 2
    if t.left == 3:
        out += "e"
    t.left += 2
    if t.left != 5:
        out += "f"
    else:
        out += "g"
    return out


def nested(h: Holder, n: int) -> int:
    fired = 0
    for i in range(n):
        h.t.left -= 7
        # a comment between the two
        if h.t.left <= 0:
            h.t.left += 20
            h.t.log.append(f"{i}")
            fired += 1
    return fired


def across(t: Timer, n: int, step_up: bool) -> list[int]:
    seen: list[int] = []
    for _ in range(n):
        if step_up:
            t.left += 1
            if t.left > 0:
                seen.append(t.left)
        else:
            t.left -= 1
            if t.left < 0:
                seen.append(t.left)
    return seen


def count_only(t: Timer, n: int) -> int:
    k = 0
    for _ in range(n):
        t.left += 1
        if t.left == 0:
            k += 1
    return k


class Clock:
    def __init__(self) -> None:
        self.ticks = 3
        self.rung = 0

    def tick(self) -> bool:
        self.ticks -= 1
        if self.ticks == 0:
            self.ticks = 3
            self.rung += 1
            return True
        return False


def drip(t: Timer) -> Iterator[int]:
    while True:
        t.left -= 1
        if t.left < 0:
            return
        yield t.left


def main() -> None:
    for v in [5, 6, 4, 0, -5, 8, 12, EDGE, EDGE - 1, -EDGE, -EDGE - 1, EDGE * 4, -EDGE * 4, 10**30, -(10**30)]:
        t = Timer(v)
        print(v, tests(t), t.left)
    h = Holder(Timer(10))
    print(nested(h, 50), h.t.left, h.t.log)
    big = Holder(Timer(10**25))
    print(nested(big, 50), big.t.left)
    print(across(Timer(EDGE - 3), 5, True))
    print(across(Timer(-EDGE + 3), 6, False))
    print(across(Timer(-(10**20)), 3, True), across(Timer(-(10**20)), 3, False))
    print(count_only(Timer(-4), 10), count_only(Timer(-EDGE - 2), 10))
    c = Clock()
    print([c.tick() for _ in range(8)], c.rung)
    print(list(drip(Timer(4))))


if __name__ == "__main__":
    main()
