# expect: ValueError: sum() of an empty list of floats
import sys


def main() -> None:
    xs = [0.5] * (1 - len(sys.argv))
    print(sum(xs))


if __name__ == "__main__":
    main()
