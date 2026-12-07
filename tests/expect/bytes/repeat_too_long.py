# expect: fatal: out of memory
"""ba *= n larger than the heap can ever hold, below SPEC.md 4.3's MemoryError size: the fatal
error at once, before any allocation is tried."""


def main() -> None:
    ba = bytearray(b"ab")
    ba *= 1 << 45
    print(len(ba))


if __name__ == "__main__":
    main()
