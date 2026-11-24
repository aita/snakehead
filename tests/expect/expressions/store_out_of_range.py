# expect: IndexError: list assignment index out of range
import sys


def main() -> None:
    xs = [1, 2]
    xs[-2] = 5
    print(xs)
    xs[len(sys.argv) + 2] = 0


if __name__ == "__main__":
    main()
