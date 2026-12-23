class Box:
    def __init__(self, n: int) -> None:
        self.n = n

    def next(self) -> Box:
        return Box(self.n + 1)


def main() -> None:
    a = [Box(1), Box(2)]
    b = [Box(3)]
    total = 0
    for x in a + b:
        y = x.next()
        total += y.n + x.n
    print(total)


if __name__ == "__main__":
    main()
