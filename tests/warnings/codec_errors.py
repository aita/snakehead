"""errors given when the program runs: Snakehead has "strict", "ignore", "replace" and
"backslashreplace", so a computed handler naming another of CPython's gives a warning that it may
differ. A literal handler gives none."""


def main() -> None:
    errors = "strict"
    print("abc".encode("ascii", errors), b"abc".decode(errors=errors), bytes("abc", "latin-1", "strict"))


if __name__ == "__main__":
    main()
