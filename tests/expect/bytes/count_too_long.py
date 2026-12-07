# expect: fatal: out of memory
"""bytearray(n) larger than the heap can ever hold, below SPEC.md 4.3's MemoryError size (2**60
bytes): the fatal error at once, before any allocation is tried (CPython tries the allocation,
and what it gives depends on the machine: 8.1 item 2)."""


def main() -> None:
    n = 1 << 50
    print(len(bytearray(n)))


if __name__ == "__main__":
    main()
