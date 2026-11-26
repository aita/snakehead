# error: 2:18: from json import loads
from json import loads


def f() -> int:
    return 1


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
