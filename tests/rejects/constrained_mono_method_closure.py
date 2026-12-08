# error: 3:5: a closure in scaled, a constrained generic method checked once per constraint, is not supported yet
class Calc:
    def scaled[T: (int, float)](self, x: T) -> T:
        f = lambda v: v * 2
        return x * 2 + f(1)


def main() -> None:
    print(Calc().scaled(2))


if __name__ == "__main__":
    main()
