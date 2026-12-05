# expect: negative count
# expect-cpython: ValueError
"""bytes(n) of a negative n: ValueError."""


def main() -> None:
    n = -1
    print(bytes(n))


if __name__ == "__main__":
    main()
