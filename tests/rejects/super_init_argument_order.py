# error: 14:26: this super().__init__ argument is not supported yet
class Base:
    def __init__(self, n: int) -> None:
        self.n = n


def grow(xs: list[int]) -> int:
    xs.append(1)
    return len(xs)


class Child(Base):
    def __init__(self, xs: list[int]) -> None:
        super().__init__(xs[0] + grow(xs))


def main() -> None:
    print(Child([1, 2]).n)


if __name__ == "__main__":
    main()
