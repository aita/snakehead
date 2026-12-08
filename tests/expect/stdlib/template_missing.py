# expect: KeyError: 'who'
# expect-line: 10
# expect-cpython: KeyError
"""string.Template.substitute() of an id the mapping lacks: CPython's KeyError with the id."""

import string


def main() -> None:
    print(string.Template("$who").substitute({}))


if __name__ == "__main__":
    main()
