# expect: 'ascii' codec can't encode character '\xe9' in position 3: ordinal not in range(128)
# expect-cpython: UnicodeEncodeError
"""Encoding a non-ASCII character as ASCII: UnicodeEncodeError."""


def main() -> None:
    s = "caf\xe9"
    print(s.encode("ascii"))


if __name__ == "__main__":
    main()
