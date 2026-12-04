# error: 7:1: make() makes Late, which is defined only later in the module's top (line 10)
def make() -> int:
    return Late().v


# CPython raises NameError here: make() makes Late, defined below
X = make()


class Late:
    def __init__(self) -> None:
        self.v = 1


def main() -> None:
    print(X)


if __name__ == "__main__":
    main()
