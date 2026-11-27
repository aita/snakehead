# error: 10:9: super().__init__(...) is called twice
class A:
    def __init__(self, v: int) -> None:
        self.v = v


class B(A):
    def __init__(self) -> None:
        super().__init__(1)
        super().__init__(2)


def main() -> None:
    print(B().v)


if __name__ == "__main__":
    main()
