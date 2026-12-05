# expect: index out of range
# expect-cpython: IndexError
"""Indexing a bytes past its end: IndexError."""


def main() -> None:
    b = b"abc"
    print(b[3])


if __name__ == "__main__":
    main()
