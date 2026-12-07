# expect: ValueError: embedded null character
# expect-line: 9
# expect-cpython: ValueError
"""A codec's name with a NUL, given when the program runs: CPython's ValueError."""


def main() -> None:
    enc = "utf-8" + "\x00"
    print(bytearray(b"abc").decode(enc))


if __name__ == "__main__":
    main()
