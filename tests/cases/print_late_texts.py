# print() writes what is before an object, then makes the object's text, which may print or raise
import sys


class Loud:
    def __init__(self, n: int) -> None:
        self.n = n

    def __str__(self) -> str:
        print("<making", self.n, end=">")
        if self.n < 0:
            raise ValueError("no text")
        return "loud" + str(self.n)


class Own(ValueError):
    def __str__(self) -> str:
        print("[own]", end="")
        xs = [str(i) + "x" * i for i in range(200)]
        if len(self.args) > 1:
            raise KeyError("own")
        return "own" + xs[7]


def show(a: Loud) -> None:
    n = a.n
    try:
        print("a", n, a)
        print([n, 2], a)
        print("a", a, "b")
        print("e", a, file=sys.stderr)
    except ValueError as e:
        print("caught", e)
        print("caught", e, file=sys.stderr)
        print("caught", e, sep="-")


def own(two: bool) -> None:
    try:
        raise Own(1, 2) if two else Own(1)
    except ValueError as e:
        print("v", e)


show(Loud(1))
show(Loud(-1))
own(False)
try:
    own(True)
except KeyError as k:
    print("key", k)
print("s", Loud(3))
kept = [Loud(5), Loud(6)]
for at, one in enumerate(kept):
    print(at, [str(i) for i in range(3)], one)
