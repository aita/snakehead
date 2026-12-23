"""The report of an exception a property's setter raises, below an __init__ that `cls(...)` in a
class method runs: the frames are the program's own."""


class Level:
    def __init__(self, n: int) -> None:
        self._n = 0
        self.n = n

    @property
    def n(self) -> int:
        return self._n

    @n.setter
    def n(self, value: int) -> None:
        if value > 9:
            raise ValueError(self.text(value))
        self._n = value

    @staticmethod
    def text(value: int) -> str:
        return "level " + str(value)

    @classmethod
    def parse(cls, s: str) -> "Level":
        return cls(int(s))


class Deep(Level):
    pass


def main() -> None:
    print(Deep.parse("4").n)
    try:
        Level.parse("x")
    except ValueError as e:
        print(e)
    print(Deep.parse("12").n)


if __name__ == "__main__":
    main()
