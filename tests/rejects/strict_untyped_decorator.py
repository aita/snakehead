# error: 6:2: function decorators are not supported yet
def deco(f):
    return f


@deco
def g() -> int:
    return 1


def main() -> None:
    print(g())


if __name__ == "__main__":
    main()
