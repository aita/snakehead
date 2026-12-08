# expect: ValueError: Invalid placeholder in string: line 2, col 2
# expect-line: 11
# expect-cpython: ValueError
"""string.Template.substitute() of an invalid placeholder on the second line: CPython counts
lines from 1, with splitlines()'s boundaries."""

import string


def main() -> None:
    print(string.Template("a\nb$").substitute({}))


if __name__ == "__main__":
    main()
