# expect: ValueError: cannot hash a nan
import sys


def main() -> None:
    x = float("nan") * len(sys.argv)
    print(hash((1, x)))


if __name__ == "__main__":
    main()
