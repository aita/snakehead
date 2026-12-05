# expect: byte must be in range(0, 256)
# expect-cpython: ValueError
"""A bytearray item set to an int outside range(256): ValueError."""


def main() -> None:
    ba = bytearray(b"abc")
    ba[0] = -1
    print(ba)


if __name__ == "__main__":
    main()
