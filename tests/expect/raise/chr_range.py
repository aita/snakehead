# expect: ValueError: chr() arg not in range(0x110000)
# expect-line: 12
# expect-cpython: ValueError
"""chr() past a C int raises ValueError, as CPython 3.14's does (3.12's raised OverflowError)."""


def main() -> None:
    try:
        print(chr(-1))
    except ValueError:
        print("caught")
    print(chr(2**31))


if __name__ == "__main__":
    main()
