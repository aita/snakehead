# expect: fatal: out of memory
"""SPEC.md 4.3: a str repeated to 2**39 bytes, below the MemoryError size: the fatal error."""


def main() -> None:
    s = "ab"
    try:
        print(len(s * (1 << 38)))
    except MemoryError:
        print("caught")


if __name__ == "__main__":
    main()
