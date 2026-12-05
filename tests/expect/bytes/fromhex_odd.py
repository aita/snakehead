# expect: fromhex() arg must contain an even number of hexadecimal digits
# expect-cpython: ValueError
"""bytes.fromhex() of an odd number of digits: ValueError."""


def main() -> None:
    s = "abc"
    print(bytes.fromhex(s))


if __name__ == "__main__":
    main()
