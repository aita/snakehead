# expect: 'ascii' codec can't decode byte 0xe9 in position 0: ordinal not in range(128)
# expect-cpython: UnicodeDecodeError
"""Decoding a byte above 127 as ASCII: UnicodeDecodeError."""


def main() -> None:
    b = bytes([233])
    print(b.decode("ascii"))


if __name__ == "__main__":
    main()
