# error: 9:26: super().__init__ arguments that use self or can raise are not supported yet
class Base:
    def __init__(self, n: int) -> None:
        self.n = n


class Child(Base):
    def __init__(self, xs: list[int]) -> None:
        super().__init__(len([x for x in xs]))


def main() -> None:
    print(Child([1, 2]).n)


if __name__ == "__main__":
    main()
