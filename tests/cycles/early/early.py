"""A read of a name a module of the cycle has not bound yet (PR 4c): early_b's top reads
early_a.X while early_a is still at its import of early_b. CPython raises AttributeError."""
import early_a


def main() -> None:
    print(early_a.X)


if __name__ == "__main__":
    main()
