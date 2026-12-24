"""What is stored into a shared object by a way of its own (setattr with a name known at run time, an int
past 64 bits) is the shared heap's: it outlives the collections of the thread that stored it."""

import threading


class Box:
    def __init__(self) -> None:
        self.n = 0
        self.s = ""
        self.xs: list[str] = []


BOX = Box()


def churn(n: int) -> int:
    total = 0
    for i in range(n):
        xs = [str(i), str(i + 1), str(i + 2)]
        total += len(xs[1]) + ((1 << 90) + i) % 3
    return total


def main(number: str, text: str) -> None:
    bad = 0
    total = 0
    for i in range(60):
        setattr(BOX, number, (1 << 200) + i)
        setattr(BOX, text, "text-" + str(i))
        total += churn(400)
        if BOX.n != (1 << 200) + i or BOX.s != "text-" + str(i):
            bad += 1
    print(bad, total > 0, threading.get_ident() > 0)


main("n", "s")
