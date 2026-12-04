# error: 11:11: `is` between a A and a B, classes neither of which derives from the other
class A:
    pass


class B:
    pass


def main() -> None:
    print(A() is B())


if __name__ == "__main__":
    main()
