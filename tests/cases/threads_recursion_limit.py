"""sys.setrecursionlimit holds for every thread, and a thread past the limit or past its own stack
raises RecursionError, which ends that thread alone."""

import sys
from threading import Thread


def down(n: int) -> int:
    return 0 if n == 0 else 1 + down(n - 1)


def endless(n: int) -> int:
    return endless(n + 1) + 1


def ask(n: int, out: list[str]) -> None:
    try:
        out.append(str(down(n)))
    except RecursionError as e:
        out.append(type(e).__name__)
    out.append(str(down(100)))


def run_off(out: list[str]) -> None:
    try:
        out.append(str(endless(0)))
    except RecursionError as e:
        out.append(type(e).__name__)
    out.append(str(down(100)))


def endless_in_threads() -> None:
    outs: list[list[str]] = [[] for _ in range(3)]
    ts = [Thread(target=run_off, args=(out,)) for out in outs]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(outs)


def in_threads(n: int) -> None:
    outs: list[list[str]] = [[] for _ in range(3)]
    ts = [Thread(target=ask, args=(n, out)) for out in outs]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(sys.getrecursionlimit(), outs)


def main() -> None:
    in_threads(900)
    endless_in_threads()
    sys.setrecursionlimit(5000)
    in_threads(3000)
    endless_in_threads()
    sys.setrecursionlimit(100_000)
    endless_in_threads()


main()
