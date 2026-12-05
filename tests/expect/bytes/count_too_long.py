# expect: MemoryError: bytes are too long
"""bytes(n) beyond the runtime's limit (2**40 bytes): MemoryError before any allocation is
tried (CPython tries the allocation, and what it gives depends on the machine)."""


def main() -> None:
    n = 1 << 50
    print(len(bytearray(n)))


if __name__ == "__main__":
    main()
