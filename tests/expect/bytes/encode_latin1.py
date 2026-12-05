# expect: 'latin-1' codec can't encode characters in position 1-2: ordinal not in range(256)
# expect-cpython: UnicodeEncodeError
"""Encoding characters above U+00FF as Latin-1: UnicodeEncodeError, the run of them named."""


def main() -> None:
    s = "a\u2603\u2603b"
    print(s.encode("latin-1"))


if __name__ == "__main__":
    main()
