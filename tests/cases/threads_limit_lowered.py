# SPDX-License-Identifier: MIT
"""A limit that one thread lowers holds in another for the next call, whatever its depth was. (It is where a
limit of 100 ends a recursion, five times as deep as one of 20 allows, in any build: compiled code reckons both in bytes of the stack.)"""
import sys
from threading import Event, Thread


class Flag:
    def __init__(self) -> None:
        self.on = False


def leaf(n: int) -> int:
    return n + 1


def step(n: int) -> int:
    # (a loop: a function without one that calls only leaf() would test nothing)
    for _ in range(2):
        n = leaf(n)
    return n


def wait_deep(deep: Event, told: Flag, out: list[str]) -> None:
    try:
        wait_deep(deep, told, out)
    except RecursionError:
        sys.setrecursionlimit(1000)  # (room for the calls here)
        out.append(str(step(1)))
        deep.set()
        while not told.on:
            pass
        # (no other function of the program is called between the flag and this)
        try:
            out.append(str(step(2)))
        except RecursionError as e:
            out.append(type(e).__name__)


def main() -> None:
    deep, told = Event(), Flag()
    out: list[str] = []
    sys.setrecursionlimit(100)
    t = Thread(target=wait_deep, args=(deep, told, out))
    t.start()
    deep.wait()
    sys.setrecursionlimit(20)
    told.on = True
    t.join()
    print(out, sys.getrecursionlimit())


main()
