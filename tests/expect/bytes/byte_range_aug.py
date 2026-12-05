# expect: byte must be in range(0, 256)
# expect-cpython: ValueError
"""ba[i] += n past 255: ValueError (the byte does not wrap)."""


def main() -> None:
    ba = bytearray(b"\xff")
    ba[0] += 1
    print(ba)


if __name__ == "__main__":
    main()
