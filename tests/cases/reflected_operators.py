"""A built-in value on the left of an operator: the class's __radd__ and its like."""


class Money:
    def __init__(self, cents: int) -> None:
        self.cents = cents

    def __add__(self, other: int) -> "Money":
        return Money(self.cents + other)

    def __radd__(self, other: int) -> "Money":
        print("radd", other)
        return Money(other + self.cents)

    def __rsub__(self, other: int) -> int:
        return other - self.cents

    def __rtruediv__(self, other: str) -> str:
        return f"{other}/{self.cents}"

    def __rmul__(self, other: float) -> float:
        return other * self.cents


def said(n: int) -> int:
    print("left", n)
    return n


def made(n: int) -> Money:
    print("right", n)
    return Money(n)


def main() -> None:
    m = Money(5)
    print((1 + m).cents, (m + 1).cents, 20 - m, "a" / m, 1.5 * m)
    print((said(1) + made(2)).cents, said(9) - made(4))


main()
