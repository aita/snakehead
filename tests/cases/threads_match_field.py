# SPDX-License-Identifier: MIT
"""A case of `match self.x.e` that stores into the field it matches, the object read from another's field, before
and after a thread was started."""

from threading import Thread


class A:
    def __init__(self, n: int) -> None:
        self.n = n


class B:
    def __init__(self, s: str) -> None:
        self.s = s


class X:
    def __init__(self, e: A | B) -> None:
        self.e = e


class Y:
    def __init__(self, x: X) -> None:
        self.x = x

    def go(self) -> str:
        match self.x.e:
            case A():
                self.x.e = B("from " + str(self.x.e.n))
                return "A"
            case B():
                self.x.e = A(len(self.x.e.s))
                return "B"


SHARED: list[Y] = []


def run() -> None:
    print(SHARED[0].go(), SHARED[0].go())


def main() -> None:
    y = Y(X(A(5)))
    print(y.go(), y.go())
    SHARED.append(y)
    t = Thread(target=run)
    t.start()
    t.join()
    e = y.x.e
    print(y.go(), str(e.n) if isinstance(e, A) else e.s)


main()
