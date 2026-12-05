# expect: bytes must be in range(0, 256)
# expect-cpython: ValueError
"""bytes() of a list with an int outside range(256): ValueError, as in CPython."""


def main() -> None:
    xs = [1, 2, 256]
    print(bytes(xs))


if __name__ == "__main__":
    main()
