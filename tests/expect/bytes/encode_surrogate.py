# expect: 'utf-8' codec can't encode character '\ud800' in position 1: surrogates not allowed
# expect-cpython: UnicodeEncodeError
"""A lone surrogate encoded as UTF-8: UnicodeEncodeError."""


def main() -> None:
    s = "a" + chr(0xD800) + "b"
    print(s.encode())


if __name__ == "__main__":
    main()
