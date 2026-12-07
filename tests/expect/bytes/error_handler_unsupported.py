# expect: LookupError: unknown error handler name 'ignore'
# expect-line: 12
"""An error handler of CPython's other than "strict", named when the program runs: Snakehead has
only "strict", so the codec's error raises LookupError, as an unknown handler does in
CPython; CPython would apply the handler (b'caf' here). Without an error it is not looked up,
as in CPython."""


def main() -> None:
    errors = "ign" + "ore"
    print("abc".encode("ascii", errors))
    print(bytes("caf\xe9", "ascii", errors))


if __name__ == "__main__":
    main()
