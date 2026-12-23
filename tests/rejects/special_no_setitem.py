# error: 14:5: Row has no __setitem__ (CPython raises TypeError)


class Row:
    def __init__(self) -> None:
        self.x = 1

    def __getitem__(self, i: int) -> int:
        return self.x


def main() -> None:
    r = Row()
    r[0] = 2


main()
