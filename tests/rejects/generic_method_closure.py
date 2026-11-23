# error: 7:9: a closure in a generic method is not supported yet
class Holder:
    def __init__(self) -> None:
        self.n = 1

    def apply[T](self, x: T) -> T:
        def same() -> T:
            return x
        return same()


def main() -> None:
    print(Holder().apply(3))


if __name__ == "__main__":
    main()
