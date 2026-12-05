# expect: MemoryError: repeated bytes are too long
"""ba *= n beyond the runtime's limit (2**40 bytes): MemoryError before any allocation is
tried."""


def main() -> None:
    ba = bytearray(b"ab")
    ba *= 1 << 45
    print(len(ba))


if __name__ == "__main__":
    main()
