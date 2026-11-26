# error: 2:1: a closure in scaled, a constrained generic function checked once per constraint, is not supported yet
def scaled[T: (int, float)](x: T) -> T:
    def by(k: int) -> int:
        return k * 2
    return x * by(1)


def main() -> None:
    print(scaled(2), scaled(1.5))


if __name__ == "__main__":
    main()
