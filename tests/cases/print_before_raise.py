"""print() writes each argument before it makes the next one's text, which may print or raise."""

import sys


class X:
    def __init__(self, n: int) -> None:
        self.n = n

    def __str__(self) -> str:
        print("<", end="")
        if self.n == 0:
            raise ValueError("x")
        return f"X{self.n}"


def ev(n: int) -> int:
    print("ev", n)
    return n


def out(n: int) -> object:
    print("file", n)
    return n


for args in [(1, 2), (1, 0), (0, 1)]:
    a, b = X(args[0]), X(args[1])
    for k in range(5):
        try:
            if k == 0:
                print("a", a, "b", b, "c")
            elif k == 1:
                print("a", 1, a, b, sep="-", end="!\n")
            elif k == 2:
                print(a, ev(3), b, sep=str(ev(4)), end=f"{ev(5)}\n")
            elif k == 3:
                print(a, b, file=sys.stdout)
            else:
                print(f"{a}{b}", b)
        except ValueError as e:
            print("|", e)
