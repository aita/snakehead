"""islice() with a stop of -2**63: a real stop the argument type can hold, not the "not given"
sentinel it used to be."""

from itertools import islice


def main() -> None:
    xs: list[int] = [1, 2, 3]
    stop: int = -9223372036854775807 - 1
    try:
        for x in islice(xs, 0, stop):
            print(x)
    except ValueError as e:
        print("ValueError", e)


if __name__ == "__main__":
    main()
