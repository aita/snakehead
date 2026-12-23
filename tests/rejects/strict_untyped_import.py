# error: 2:20: from pickle import loads
from pickle import loads


def f() -> int:
    return 1


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
