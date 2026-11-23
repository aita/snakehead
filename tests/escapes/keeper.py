"""Classes and functions of another module, which keep or borrow what they are given
(tests/escapes/borrow.py imports them)."""


class Box:
    def __init__(self, n: int) -> None:
        self.n = n


class Shelf:
    def __init__(self) -> None:
        self.boxes: list[Box] = []

    def keep(self, b: Box) -> None:
        self.boxes.append(b)


def peek(b: Box) -> int:
    return b.n


def make(n: int) -> Box:
    return Box(n)
