# expect: OverflowError: integer overflow
# expect-not: caught
# expect-line: 10
"""A conversion to int past 64 bits is not caught by `except Exception` (C1): CPython gives
the larger int, so a 64-bit one stays a fault that stops the program until arbitrary precision
(C9). Int arithmetic itself wraps (SPEC.md 3.3, tests/expect/expressions/int_wraps.py)."""


def convert(x: float) -> int:
    return int(x)


def guarded(x: float) -> int:
    try:
        return convert(x)
    except Exception:
        print("caught")
        return 0
    finally:
        print("finally ran")


def main() -> None:
    print(guarded(2.0**70))


if __name__ == "__main__":
    main()
