# SPDX-License-Identifier: MIT
"""threading.Barrier: rounds of several threads, the action, abort, reset, a timeout, the errors."""

from __future__ import annotations

import threading
from threading import Barrier, BrokenBarrierError, Lock, Thread

lock = Lock()
log: list[str] = []


def note(text: str) -> None:
    with lock:
        log.append(text)


def drain() -> list[str]:
    out = sorted(log)
    log.clear()
    return out


# -- rounds: no thread is in the next before all have ended the last
rounds: list[int] = []
arrived: list[int] = [0]


def action() -> None:
    rounds.append(arrived[0])


def run(barrier: Barrier, indexes: list[int]) -> None:
    for _ in range(50):
        with lock:
            arrived[0] += 1
        i = barrier.wait()
        with lock:
            indexes.append(i)


def check_rounds() -> None:
    barrier = Barrier(4, action)
    indexes: list[int] = []
    threads = [Thread(target=run, args=(barrier, indexes)) for _ in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(
        rounds == [4 * (i + 1) for i in range(50)], [indexes.count(i) for i in range(4)]
    )
    print(barrier.parties, barrier.n_waiting, barrier.broken)


# -- broken barriers


def waits(barrier: Barrier, timeout: float | None) -> None:
    try:
        barrier.wait(timeout)
        note("passed")
    except BrokenBarrierError as e:
        note(f"broken {str(e)!r}")


def until_waiting(barrier: Barrier, n: int) -> None:
    while barrier.n_waiting < n:
        pass


def start(barrier: Barrier, n: int, timeout: float | None = None) -> list[Thread]:
    threads = [Thread(target=waits, args=(barrier, timeout)) for _ in range(n)]
    for t in threads:
        t.start()
    return threads


def check_abort() -> None:
    barrier = Barrier(3)
    threads = start(barrier, 2)
    until_waiting(barrier, 2)
    barrier.abort()
    for t in threads:
        t.join()
    print("abort", drain(), barrier.broken, barrier.n_waiting)
    waits(barrier, None)
    print("after", drain())
    barrier.reset()
    print("reset", barrier.broken)
    for t in start(barrier, 3):
        t.join()
    print("again", drain(), barrier.broken)


def check_reset() -> None:
    barrier = Barrier(3)
    threads = start(barrier, 2)
    until_waiting(barrier, 2)
    barrier.reset()
    for t in threads:
        t.join()
    print("reset while waiting", drain(), barrier.broken)


def check_timeout() -> None:
    barrier = Barrier(2, timeout=0.01)
    waits(barrier, None)
    print("the default timeout", drain(), barrier.broken)
    other = Barrier(2)
    waits(other, 0.01)
    waits(other, None)
    print("a timeout", drain(), other.broken)


def fails() -> None:
    raise KeyError("action")


def meets(barrier: Barrier) -> None:
    try:
        barrier.wait()
        note("passed")
    except BrokenBarrierError:
        note("broken")
    except KeyError as e:
        note(f"KeyError {e}")


def check_action_error() -> None:
    barrier = Barrier(3, action=fails)
    threads = [Thread(target=meets, args=(barrier,)) for _ in range(3)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print("an action that raises", drain(), barrier.broken)


def main() -> None:
    check_rounds()
    check_abort()
    check_reset()
    check_timeout()
    check_action_error()
    print(
        Barrier(1).wait(),
        issubclass(BrokenBarrierError, RuntimeError),
        threading.Barrier(3).parties,
    )
    try:
        Barrier(0)
    except ValueError as e:
        print("ValueError", e)
    text = repr(Barrier(2))
    print(text[: text.index(" at ")], text[text.index(": ") :])
    broken = Barrier(2)
    broken.abort()
    print(repr(broken).endswith(": broken>"))


if __name__ == "__main__":
    main()
