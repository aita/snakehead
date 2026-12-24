# expect: OverflowError: the int of this float does not fit in 64 bits
# expect-not: went on
# expect-line: 10
"""A conversion of a float to an int of 64 bits that does not fit is an OverflowError, which stops a program
that does not catch it. Int arithmetic itself wraps (SPEC.md 3.3, tests/expect/expressions/int_wraps.py)."""


def convert(x: float) -> int:
    return int(x)


def guarded(x: float) -> int:
    try:
        return convert(x)
    finally:
        print("finally ran")


def main() -> None:
    print(guarded(2.0**70))
    print("went on")


if __name__ == "__main__":
    main()
