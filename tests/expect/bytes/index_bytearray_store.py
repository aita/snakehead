# expect: bytearray index out of range
# expect-cpython: IndexError
"""Storing past a bytearray's end: IndexError."""


def main() -> None:
    ba = bytearray(2)
    ba[-3] = 1
    print(ba)


if __name__ == "__main__":
    main()
