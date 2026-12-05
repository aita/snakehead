# expect: OverflowError: integer overflow
# expect-not: caught
# expect-line: 9
"""An int's overflow is not caught by `except Exception` (C1): CPython's int does not
overflow, so a 64-bit one stays a fault that stops the program until arbitrary precision (C9)."""


def mul(a: int, b: int) -> int:
    return a * b


def guarded(a: int, b: int) -> int:
    try:
        return mul(a, b)
    except Exception:
        print("caught")
        return 0
    finally:
        print("finally ran")


def main() -> None:
    print(guarded(2**62, 8))


if __name__ == "__main__":
    main()
