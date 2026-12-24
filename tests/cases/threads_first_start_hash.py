# SPDX-License-Identifier: MIT
"""The first thread is started by a __hash__ that a built-in calls in the middle of a loop which stores into a
module variable's list: from there on the list is shared, and each store in the loop is seen whole."""

from threading import Thread

TABLE: list[int] = [0] * 8
STOP: list[bool] = [False]
STARTED: list[Thread] = []


def grow() -> None:
    while not STOP[0]:
        TABLE.append(1)
        if len(TABLE) > 3000:
            del TABLE[8:]


def start() -> None:
    if not STARTED:
        t = Thread(target=grow)
        STARTED.append(t)
        t.start()


class W:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        start()
        return self.n


def work(ws: list[W]) -> int:
    xs = TABLE
    bad = 0
    for i in range(200000):
        if i == 1000 and len(set(ws)) != 1:
            bad += 1
        xs[0] = i
        if xs[0] != i:
            bad += 1
    return bad


def main() -> None:
    w = W(1)
    print(work([w]))
    STOP[0] = True
    for t in STARTED:
        t.join()
    print(len(STARTED))


main()
