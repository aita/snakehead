"""A thread whose print() waits for a slow reader holds up no other thread (tests/io_test.py reads the output last)."""

import sys
import threading


class Node:
    def __init__(self, value: int) -> None:
        self.value = value
        self.near = [value]


SHARED: list[Node] = [Node(0) for _ in range(100)]


def talk() -> None:
    for i in range(100_000):
        print("line", i, len(SHARED))


def main() -> None:
    t = threading.Thread(target=talk)
    t.start()
    # (the other thread waits by now, or will: a collection of what the two share stops it)
    for i in range(1_000_000):
        SHARED[i % 100] = Node(i)
    print("worked", sum(n.value for n in SHARED), file=sys.stderr)
    t.join()
    print("the end")


main()
