"""A program with threads whose host may run a part of it on a thread of its own (shares_run.cpp; tests/host_shares_test.py)."""

from threading import Lock

lock = Lock()


class Counter:
    """Nothing in the program gives one to a thread; the host may."""

    def __init__(self) -> None:
        self.n = 0
        self.names: list[str] = []


def setup() -> Counter:
    return Counter()


def add(c: Counter, name: str) -> None:
    for _ in range(1000):
        with lock:
            c.n += 1
    with lock:
        c.names.append(name)


def hold() -> None:
    lock.acquire()


def report(c: Counter) -> str:
    return f"{c.n} {sorted(c.names)}"
