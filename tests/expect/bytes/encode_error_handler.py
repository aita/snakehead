# expect: LookupError: unknown error handler name 'bogus'
# expect-line: 11
# expect-cpython: LookupError
"""An error handler named when the program runs: CPython looks it up only when the codec meets
an error, and an unknown one is its LookupError."""


def main() -> None:
    errors = "bogus"
    print("abc".encode("ascii", errors))   # no error met: b'abc'
    print("caf\xe9".encode("ascii", errors))


if __name__ == "__main__":
    main()
