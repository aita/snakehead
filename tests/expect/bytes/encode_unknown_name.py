# expect-line: 9
# expect-cpython: LookupError
# expect: LookupError: unknown encoding: Bogus Codec
"""A codec named when the program runs that is unknown: CPython's LookupError."""


def main() -> None:
    enc = "Bogus" + " Codec"
    print("abc".encode(enc))


if __name__ == "__main__":
    main()
