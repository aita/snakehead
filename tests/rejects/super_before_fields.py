# error: 10:9: self is used before every field is assigned (super().describe() gets it): assign the fields first in __init__
class A:
    def describe(self) -> str:
        return "a"


class B(A):
    def __init__(self, n: int) -> None:
        self.n = n
        super().describe()
        self.m = n + 1


def main() -> None:
    print(B(1).m)


if __name__ == "__main__":
    main()
