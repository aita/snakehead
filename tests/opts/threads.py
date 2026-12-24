"""probe in a program with threads: only where the operand reads nothing that another thread may change."""

import threading

STEP = 1
COUNTS: dict[str, int] = {}


class Box:
    def __init__(self) -> None:
        self.counts: dict[str, int] = {}
        self.step = 1

    def add(self, k: str, n: int, ns: list[int]) -> None:
        self.counts[k] = self.counts.get(k, 0) + 1
        self.counts[k] = self.counts.get(k, 0) + n * 2
        COUNTS[k] = COUNTS.get(k, 0) + n
        self.counts[k] = self.counts.get(k, 0) + self.step
        self.counts[k] = self.counts.get(k, 0) + STEP
        self.counts[k] = self.counts.get(k, 0) + len(ns)


def main() -> None:
    global STEP
    STEP = 2
    b = Box()
    t = threading.Thread(target=b.add, args=("a", 1, [1]))
    t.start()
    t.join()
    print(b.counts, COUNTS)


if __name__ == "__main__":
    main()
