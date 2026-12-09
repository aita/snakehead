# error: 6:1: g is defined twice in this module (first on line 2)
def g() -> int:
    return 1


def g() -> int:
    return 2


def main() -> None:
    print(g())


if __name__ == "__main__":
    main()
