# expect: attempt to assign bytes of size 1 to extended slice of size 2
# expect-cpython: ValueError
"""A bytearray's extended slice assigned bytes of another length: ValueError."""


def main() -> None:
    ba = bytearray(b"abcd")
    ba[::2] = b"x"
    print(ba)


if __name__ == "__main__":
    main()
