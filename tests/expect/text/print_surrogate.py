# expect: 'utf-8' codec can't encode character '\ud800' in position 0: surrogates not allowed
# expect-cpython: UnicodeEncodeError
"""print() of a lone surrogate: CPython's stdout UnicodeEncodeError, before anything of the line
is written."""


def main() -> None:
    print("before")
    print(chr(0xD800))
    print("after")


if __name__ == "__main__":
    main()
