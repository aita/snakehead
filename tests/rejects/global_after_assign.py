# error: 7:5: name 'N' is assigned to before global declaration (CPython's SyntaxError
N = 0


def g() -> None:
    N = 1
    global N


def main() -> None:
    g()


if __name__ == "__main__":
    main()
