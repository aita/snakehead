# SPDX-License-Identifier: MIT
"""A limit that one thread lowers holds in another for the next call, whatever its depth was. (3000 activations take more of
the stack than a limit of 20 allows, by far; the main thread's few do not.)"""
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


def wait_deep(n: int, deep: Event, told: Flag, out: list[str]) -> None:
    if n > 0:
        wait_deep(n - 1, deep, told, out)
        return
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
    sys.setrecursionlimit(5000)
    t = Thread(target=wait_deep, args=(3000, deep, told, out))
    t.start()
    deep.wait()
    sys.setrecursionlimit(20)
    told.on = True
    t.join()
    print(out, sys.getrecursionlimit())


main()
