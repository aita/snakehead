# error: 17:14: __iter__ of Up must give an Iterator[T]


class Up:
    def __init__(self) -> None:
        self.n = 0

    def __iter__(self) -> "Up":
        return self

    def __next__(self) -> int:
        self.n += 1
        return self.n


def main() -> None:
    for x in Up():
        print(x)
        break


main()
