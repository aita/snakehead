# error: 19:11: printing a P is not supported yet


class P:
    def __init__(self) -> None:
        self.x = 1


class Box[T]:
    def __init__(self, xs: list[T]) -> None:
        self.xs = xs

    def __repr__(self) -> str:
        return f"Box({self.xs!r})"


def main() -> None:
    b = Box([P()])
    print(b)


main()
