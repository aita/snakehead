# expect: ValueError: Invalid placeholder in string: line 1, col 3
# expect-line: 11
# expect-cpython: ValueError
"""string.Template.substitute() of an invalid placeholder: CPython 3.14's ValueError, with
the line and column CPython gives (the position after the `$`)."""

import string


def main() -> None:
    print(string.Template("ab$9").substitute({}))


if __name__ == "__main__":
    main()
