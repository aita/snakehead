# error: 3:1: f is defined only later in the module's top (line 6)
# CPython raises NameError here: f is defined below
X = f()


def f() -> int:
    return 1


def main() -> None:
    print(X)


if __name__ == "__main__":
    main()
