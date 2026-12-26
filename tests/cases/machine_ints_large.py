# A machine integer beside a constant past the small ints (2**62 and on): what is given back makes no new int where none
# was said to be made (a build with threads and --stress asks: Shadow.no_room).
from typing import Final

TOP: Final = 2**63 - 1
LOW: Final = -(2**62) - 1


class Kept:
    def __init__(self, n: int) -> None:
        self.n = n & 1023

    def greatest(self) -> int:
        return max(self.n, TOP)

    def chosen(self, b: bool) -> int:
        x = self.n if b else TOP
        return x

    def direct(self, b: bool) -> int:
        return self.n if b else LOW

    def again(self, b: bool) -> int:
        x = LOW
        if b:
            x = self.n
        y = x
        return y


def greatest(n: int) -> int:
    return max(n, TOP)


def least(n: int) -> int:
    return min(n, LOW, 5)


def chosen(b: bool, n: int) -> int:
    x = TOP if b else n
    return x


def direct(b: bool, n: int) -> int:
    return TOP if b else n


def loop(n: int) -> int:
    x = n
    for i in range(n):
        x = TOP if i == 2 else n
    return x


def both(b: bool, n: int) -> tuple[int, list[int]]:
    x = LOW if b else n
    return (x, [x, n])


def main() -> None:
    k = Kept(5000)
    for b in (True, False):
        print(k.greatest(), k.chosen(b), k.direct(b), k.again(b), greatest(3), least(4), chosen(b, 5), direct(b, 6), loop(2), loop(5), both(b, 9))
        print(max(k.chosen(b), direct(b, 1)), chosen(b, 2) + 1, loop(3) - loop(1))


main()
