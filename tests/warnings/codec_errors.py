"""errors given when the program runs: only "strict" is supported, so where the codec meets
an error another CPython handler raises LookupError where CPython applies it: a warning that it
may differ. A literal errors gives none."""


def main() -> None:
    errors = "strict"
    print("abc".encode("ascii", errors), b"abc".decode(errors=errors), bytes("abc", "latin-1", "strict"))


if __name__ == "__main__":
    main()
