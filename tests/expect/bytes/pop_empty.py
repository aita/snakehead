# expect: pop from empty bytearray
# expect-cpython: IndexError
"""pop() of an empty bytearray: IndexError."""


def main() -> None:
    ba = bytearray()
    print(ba.pop())


if __name__ == "__main__":
    main()
