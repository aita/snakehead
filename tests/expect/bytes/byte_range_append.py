# expect: byte must be in range(0, 256)
# expect-cpython: ValueError
"""bytearray.append() of 256: ValueError."""


def main() -> None:
    ba = bytearray()
    ba.append(256)
    print(ba)


if __name__ == "__main__":
    main()
