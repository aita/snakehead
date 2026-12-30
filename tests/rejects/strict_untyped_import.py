# error: 2:20: from shelve import open
from shelve import open


def f() -> int:
    return 1


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
