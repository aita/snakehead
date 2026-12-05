# expect: 'utf-8' codec can't decode byte 0xff in position 1: invalid start byte
# expect-cpython: UnicodeDecodeError
"""Decoding bytes that are not UTF-8: UnicodeDecodeError, with CPython's message."""


def main() -> None:
    b = b"a\xffb"
    print(b.decode())


if __name__ == "__main__":
    main()
