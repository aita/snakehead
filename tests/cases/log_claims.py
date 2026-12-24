# SPDX-License-Identifier: MIT
"""snakehead.log in a @noraise function, in a job, in a __repr__ that a log call runs, and in a generator that closes."""
import sys
from collections.abc import Iterator
from concurrent.futures import InterpreterPoolExecutor

from snakehead import log, noraise


class Node:
    def __init__(self, name: str) -> None:
        self.name = name
        self.shown = 0

    def __repr__(self) -> str:
        self.shown += 1
        log.info("shown", name=self.name)
        return f"Node({self.name}, {self.shown})"


@noraise
def quiet(n: int) -> None:
    log.info("cannot raise", n=n)
    log.bind(a=1).warning("nor here", ns=[n, n])


def job(n: int) -> int:
    log.info("in a job", n=n)
    log.logger("job").info("another name", n=[n])
    return n + 1


def walk() -> Iterator[int]:
    try:
        log.info("before")
        yield 1
        yield 2
    finally:
        log.info("closed")


def main() -> None:
    log.configure(sink=log.Text(sys.stdout, time=False))
    quiet(1)
    n = Node("n")
    log.info("one", n=n)
    # shown twice in one record; the field is read before either
    log.info("two", shown=n.shown, a=n, b=[n])
    print(n.shown)
    with InterpreterPoolExecutor(max_workers=1) as ex:
        futures = [ex.submit(job, i) for i in range(2)]
    print([f.result() for f in futures])
    for i in walk():
        log.info("walking", i=i)
        break
    total = 0
    for i in range(20000):
        # (garbage enough for collections while records are made)
        log.debug("off", i=i, xs=[i])
        with log.capture() as cap:
            if i % 100 == 0:
                log.info("on", i=i, xs=[str(i)] * 3, d={"k": [i, str(i)]})
        total += len(cap.records)
    print(total)


if __name__ == "__main__":
    main()
