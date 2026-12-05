# expect: 'utf-8' codec can't decode bytes in position 1-2: unexpected end of data
# expect-cpython: UnicodeDecodeError
"""A UTF-8 sequence cut short at the end: UnicodeDecodeError."""


def main() -> None:
    b = b"a\xe2\x98"
    print(b.decode("utf-8"))


if __name__ == "__main__":
    main()
