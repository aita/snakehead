# expect: subsection not found
# expect-cpython: ValueError
"""bytes.index() of a missing part: ValueError."""


def main() -> None:
    b = b"abc"
    print(b.index(b"d"))


if __name__ == "__main__":
    main()
