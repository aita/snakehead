# error: 6:2: an untyped decorator makes g untyped
def deco(f):
    return f


@deco
def g() -> int:
    return 1


def main() -> None:
    print(g())


if __name__ == "__main__":
    main()
