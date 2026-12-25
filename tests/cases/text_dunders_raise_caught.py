"""A __repr__, an __eq__ and a __hash__ that raise inside an operation of the runtime's: nothing of the text is
printed, nothing after them runs, and the exception is caught where the operation is."""

from dataclasses import dataclass


class Bad:
    def __repr__(self) -> str:
        raise ValueError("no repr")


class Odd:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, o: object) -> bool:
        if self.n == 3:
            raise RuntimeError("no eq")
        return isinstance(o, Odd) and o.n == self.n

    def __hash__(self) -> int:
        if self.n == 4:
            raise KeyError("no hash")
        return 1


@dataclass
class Box:
    b: Bad
    n: int


def show(k: int) -> None:
    match k:
        case 0:
            print("x", [Bad()], 2)
        case 1:
            print("x", {1: Bad()})
        case 2:
            print(str((1, Bad())))
        case 3:
            print(f"a{Bad()}b{k}")
        case 4:
            print(Box(Bad(), 1))
        case 5:
            print([Odd(3)] == [Odd(3)])
        case 6:
            print(Odd(1) in [Odd(3)])
        case 7:
            print({Odd(3): 1}[Odd(1)])
        case 8:
            print(len({Odd(4): 1}))
        case 9:
            print([Odd(3)].index(Odd(2)))
        case 10:
            [Odd(3)].remove(Odd(2))
        case 11:
            print([Odd(2), Odd(3)].count(Odd(1)))
        case 12:
            print("a\ud800", "b")
        case 13:
            print("b", chr(0xD801))
        case 14:
            print(len({Odd(1), Odd(4)}))
        case 15:
            print(repr([[Bad()]]), "after")
        case _:
            print("end")


def main() -> None:
    for k in range(19):
        try:
            show(k)
        except Exception as e:
            print()
            print(k, type(e).__name__, e)


main()
