"""print() evaluates every argument before it converts any to text: a class's __str__
runs only after the other arguments are evaluated, as CPython does (remora t91
review). The one-argument form and sep=/end= keep their usual output."""


class P:
    def __init__(self, n: int) -> None:
        self.n = n

    def __str__(self) -> str:
        print("str")
        return "P"


def g() -> int:
    print("g")
    return 1


def main() -> None:
    q = P(7)
    print()
    print("one")
    print(P(1))
    print(P(1), g())
    print(P(2), q.n)
    print(P(3), g(), sep="-")
    print(P(4), g(), end="!")
    print()


if __name__ == "__main__":
    main()
