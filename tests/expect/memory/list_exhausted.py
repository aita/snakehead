# expect: fatal: out of memory
# expect-not: MemoryError
"""SPEC.md 4.3: running out of memory is not catchable. [0] * 2**36 asks for 2**39 bytes, below
the MemoryError size (2**60) but more than the heap can ever hold: the fatal error, and no except
clause or finally runs (CPython raises MemoryError here on most machines: 8.1 item 2)."""


def main() -> None:
    n = 1 << 36
    try:
        xs = [0] * n
        print(len(xs))
    except MemoryError:
        print("caught")
    finally:
        print("finally")


if __name__ == "__main__":
    main()
