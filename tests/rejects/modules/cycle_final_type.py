# error: 5:12: annotate it in lib.fk_a (K: Final[T] = ...)
import lib.fk_a


def main() -> None:
    print(lib.fk_a.K)


if __name__ == "__main__":
    main()
