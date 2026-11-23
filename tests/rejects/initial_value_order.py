# error: 9:18: this initial value is not supported yet
def grow(xs: list[int]) -> int:
    xs.append(1)
    return len(xs)


class Box:
    def __init__(self, xs: list[int]) -> None:
        self.n = xs[0] + grow(xs)


def main() -> None:
    print(Box([1, 2]).n)


if __name__ == "__main__":
    main()
