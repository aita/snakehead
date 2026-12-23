# expect: OverflowError
import sys


def main() -> None:
    x = 1e300 * len(sys.argv)
    print(round(x))


if __name__ == "__main__":
    main()
