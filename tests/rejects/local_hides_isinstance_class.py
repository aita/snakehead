# error: 8:25: isinstance() with a type that is not a member of C | int
class C:
    pass


def main() -> None:
    x: C | int = 1
    print(isinstance(x, C))
    C = 3
    print(C)


if __name__ == "__main__":
    main()
