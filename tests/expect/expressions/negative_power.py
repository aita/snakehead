# expect: ValueError: an int to a negative power (CPython gives a float)
import sys


def main() -> None:
    n = 2 - len(sys.argv) * 3
    print(2 ** n)


if __name__ == "__main__":
    main()
