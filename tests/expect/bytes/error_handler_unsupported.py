# expect: LookupError: unknown error handler name 'xmlcharrefreplace'
# expect-line: 11
"""An error handler of CPython's other than the four Snakehead applies, named when the program
runs: where the codec meets an error Snakehead raises LookupError, as it does for one it does not
know at all; CPython would apply it. Without an error it is not looked up, as in CPython."""


def main() -> None:
    errors = "xmlcharref" + "replace"
    print("abc".encode("ascii", errors))
    print(bytes("caf\xe9", "ascii", errors))


if __name__ == "__main__":
    main()
