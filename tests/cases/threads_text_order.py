# SPDX-License-Identifier: MIT
# tests/cases/text_order.py in a program that starts a thread, whose reads of shared places are loads
import threading
from dataclasses import dataclass


class Shown:
    def __init__(self, x: int) -> None:
        self.x = x
        self.n = 0

    def __repr__(self) -> str:
        global shown, count
        shown = Shown(self.x + 1)
        count += 1
        self.n += 1
        return f"S{self.x}"

    def text(self) -> str:
        return f"{self} {self.n} {self.n + 1} {self}"


@dataclass
class Pair:
    a: Shown
    b: int


class Holder:
    def __init__(self) -> None:
        self.s = Shown(1)
        self.o: Shown | None = Shown(50)
        self.u: Shown | int = Shown(60)
        self.n = 0


class Swap:
    def __init__(self, h: Holder) -> None:
        self.h = h

    def __str__(self) -> str:
        self.h.s = Shown(self.h.s.x + 10)
        self.h.o = None
        self.h.u = 4
        self.h.n += 1
        return "swap"


shown = Shown(1)
count = 0
print(f"{shown} {shown}")
print(f"{shown} {count} {count + 1} {count!r}")
print(f"{shown!s} {shown!r} {str(shown):>5} {shown}")
print("%s %s %d" % (shown, shown, count))
print("{} {} {}".format(shown, shown, count))
print([shown, shown], shown, shown)
h = Holder()
w = Swap(h)
print(f"{w} {h.s} {h.n} {h.n + 1} {h.o} {h.u}")
print(f"{h.s} {h.n} {w} {h.s} {h.n} {h.n * 2}")
h = Holder()
w = Swap(h)
print(f"{h.o} {h.u} {w} {h.o} {h.u}")
print(f"{[shown]} {(shown, 1)} {shown} {({1: shown})} {count}")
print(f"{Pair(shown, count)} {count} {Pair(shown, count)}")
print(shown.text())
print(f"{shown}" + f"{shown} {count}")
xs = [1, 2]


class Pop:
    def __str__(self) -> str:
        xs.append(len(xs) + 1)
        return "pop"


p = Pop()
print(f"{p} {len(xs)} {xs[-1]} {xs} {p} {xs} {xs[len(xs) - 1]}")

def go() -> None:
    print(1)


t = threading.Thread(target=go)
t.start(); t.join()
