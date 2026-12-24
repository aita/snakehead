# SPDX-License-Identifier: MIT
"""A limit set by one thread holds in another for a call of a function that calls nothing."""
import sys
from threading import Event, Thread


class Flag:
    def __init__(self) -> None:
        self.on = False


def leaf(n: int) -> int:
    return n + 1


def wait_deep(n: int, deep: Event, told: Flag, out: list[str]) -> None:
    if n > 0:
        wait_deep(n - 1, deep, told, out)
        return
    out.append(str(leaf(1)))
    deep.set()
    while not told.on:
        pass
    # (no other function of the program is called between the flag and this)
    try:
        out.append(str(leaf(2)))
    except RecursionError as e:
        out.append(type(e).__name__)


def main() -> None:
    deep, told = Event(), Flag()
    out: list[str] = []
    t = Thread(target=wait_deep, args=(400, deep, told, out))
    t.start()
    deep.wait()
    sys.setrecursionlimit(300)
    told.on = True
    t.join()
    print(out, sys.getrecursionlimit())


main()
