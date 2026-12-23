"""What is proven in a program that starts threads (tests/relations/threads.threads.txt, `--as-threaded`):
only of a list the function made and never let out of it, and of what cannot change. Without
threads (threads.txt) every index here is proven."""


class Box:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs
        self.n = 0

    def total(self) -> int:
        t = 0
        for i in range(len(self.xs)):
            t += self.xs[i]  # a field's list
        return t


def given(xs: list[int]) -> int:
    t = 0
    for i in range(len(xs)):
        t += xs[i]  # a parameter: the caller may have shared it
    return t


def made(n: int) -> list[int]:
    out = [0] * 8
    for i in range(8):
        out[i] = n + i  # made here, and only returned
    return out


def let_out(box: Box) -> int:
    out = [1, 2, 3]
    box.xs = out
    return out[2]  # stored in an object: another thread may reach it


def unchanging(s: str) -> str:
    t = ""
    for i in range(len(s)):
        t = s[i] + t  # a str never changes
    return t


def locals_stay(xs: list[int], n: int) -> int:
    if n > 0:
        return len(xs) // n  # n is a local: no thread changes it
    return 0


print(Box([1, 2]).total(), given([1]), made(3), let_out(Box([])), unchanging("abc"), locals_stay([1], 1))
