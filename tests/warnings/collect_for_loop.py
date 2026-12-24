"""A while loop until collect_for() is True: it never ends under a host that drives the program."""
from snakehead.runtime import collect_for


def drain() -> None:
    while not collect_for(1000):
        pass


def bounded() -> None:
    for _ in range(100):
        if collect_for(1000):
            break


drain()
bounded()
