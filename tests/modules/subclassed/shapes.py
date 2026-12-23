from dataclasses import dataclass


@dataclass
class A:
    n: int


def same(a: A, b: A) -> bool:
    return a == b


def show(a: A) -> None:
    print(a, [a])


def within(a: A, xs: list[A]) -> bool:
    return a in xs


class Bag:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def __len__(self) -> int:
        return len(self.xs)

    def __iadd__(self, other: list[int]) -> "Bag":
        self.xs += other
        return self


def grow(b: Bag | None) -> str:
    if b:
        b += [1]
        return str(len(b))
    return "empty"
