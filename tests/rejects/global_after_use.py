# error: 7:5: name 'N' is used prior to global declaration (CPython's SyntaxError
N = 0


def f() -> None:
    print(N)
    global N
    N = 2


def main() -> None:
    f()


if __name__ == "__main__":
    main()
