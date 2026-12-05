# expect: ValueError: cannot convert float NaN to integer
# expect-line: 8
# expect-cpython: ValueError
"""int() of a nan raises ValueError, as CPython's does, and an except clause catches it."""


def whole(x: float) -> int:
    return int(x)


def main() -> None:
    try:
        print(whole(float("inf")))
    except OverflowError:
        print("caught")
    print(whole(float("nan")))


if __name__ == "__main__":
    main()
