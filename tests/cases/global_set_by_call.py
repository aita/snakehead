"""A module variable a function assigns through `global`, called at the top before the top's own
assignment, then read by another function: the read sees the first function's value, as in
CPython (the order check counts the call's assignment; the variable's flag is set by it)."""


def setx() -> None:
    global X
    X = 5


def show() -> None:
    print("X is", X)


setx()
show()
X: int = 1


def main() -> None:
    show()


if __name__ == "__main__":
    main()
