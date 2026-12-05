# expect: non-hexadecimal number found in fromhex() arg at position 3
# expect-cpython: ValueError
"""bytes.fromhex() of a non-hex digit: ValueError."""


def main() -> None:
    s = "ab zz"
    print(bytes.fromhex(s))


if __name__ == "__main__":
    main()
