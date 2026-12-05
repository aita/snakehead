# expect: value not found in bytearray
# expect-cpython: ValueError
"""remove() of a byte the bytearray lacks: ValueError."""


def main() -> None:
    ba = bytearray(b"abc")
    ba.remove(100)
    print(ba)


if __name__ == "__main__":
    main()
