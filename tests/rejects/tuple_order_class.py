# error: 12:11: ordering tuple[V, V] is supported when its items are ints, floats, strs, bools or such tuples yet


class V:
    def __init__(self) -> None:
        self.x = 1


def main() -> None:
    a = (V(), V())
    b = (V(), V())
    print(a < b)


if __name__ == "__main__":
    main()
