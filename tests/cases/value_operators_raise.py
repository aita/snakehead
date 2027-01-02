# An operator of a class that is held by value raises: nothing after it runs, wherever its result goes.
from dataclasses import dataclass


class V:
    def __init__(self, x: int) -> None:
        self.x = x

    def __add__(self, o: int) -> int:
        if o > 1:
            raise ValueError("too much")
        return self.x + o

    def __sub__(self, o: int) -> "V":
        if o > 1:
            raise ValueError("less")
        return V(self.x - o)


@dataclass(frozen=True)
class F:
    x: int

    def __add__(self, o: int) -> int:
        if o > 1:
            raise ValueError("too much")
        return self.x + o

    def __sub__(self, o: int) -> "F":
        if o > 1:
            raise ValueError("less")
        return F(self.x - o)


def add(seen: list[str], x: str) -> int:
    seen.append(x)
    return 1


def own(v: V) -> None:
    seen: list[str] = []
    try:
        v + 2
        seen.append("after a statement")
    except ValueError as e:
        print(e)
    try:
        y = v + 2
        seen.append("after an assignment")
        print(y)
    except ValueError as e:
        print(e)
    try:
        if v + 2 > 0:
            seen.append("after a condition")
        seen.append("after an if")
    except ValueError as e:
        print(e)
    try:
        w = v - 2
        seen.append("after a value")
        print(w.x)
    except ValueError as e:
        print(e)
    try:
        w = v
        w -= 2
        seen.append("after -=")
        print(w.x)
    except ValueError as e:
        print(e)
    try:
        seen.append(str((v - 1 - 2).x))
    except ValueError as e:
        print(e)
    try:
        for i in range(v + 2):
            seen.append("a round")
    except ValueError as e:
        print(e)
    try:
        t = (v + 2, add(seen, "a later part"))
        print(len(t))
    except ValueError as e:
        print(e)
    print(seen)


def frozen(v: F) -> None:
    seen: list[str] = []
    try:
        v + 2
        seen.append("after a statement")
    except ValueError as e:
        print(e)
    try:
        y = v + 2
        seen.append("after an assignment")
        print(y)
    except ValueError as e:
        print(e)
    try:
        if v + 2 > 0:
            seen.append("after a condition")
        seen.append("after an if")
    except ValueError as e:
        print(e)
    try:
        w = v - 2
        seen.append("after a value")
        print(w.x)
    except ValueError as e:
        print(e)
    try:
        w = v
        w -= 2
        seen.append("after -=")
        print(w.x)
    except ValueError as e:
        print(e)
    try:
        seen.append(str((v - 1 - 2).x))
    except ValueError as e:
        print(e)
    try:
        for i in range(v + 2):
            seen.append("a round")
    except ValueError as e:
        print(e)
    try:
        t = (v + 2, add(seen, "a later part"))
        print(len(t))
    except ValueError as e:
        print(e)
    print(seen)


class Deep:
    def __init__(self, n: int) -> None:
        self.n = n

    def __add__(self, o: int) -> int:
        if self.n == 0:
            return o
        return Deep(self.n - 1) + (o + 1)


def deep(seen: list[str]) -> None:
    try:
        Deep(1_000_000) + 1  # (more than any stack holds: a release build needs some 50 bytes a call)
        seen.append("after a recursion")
    except RecursionError:
        print("RecursionError")


def main() -> None:
    own(V(3))
    frozen(F(3))
    seen: list[str] = []
    deep(seen)
    print(seen, V(3) + 1, (F(3) - 1 - 1).x)


if __name__ == "__main__":
    main()
