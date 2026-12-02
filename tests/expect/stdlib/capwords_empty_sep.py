# expect: ValueError: empty separator
"""string.capwords() with an empty separator: str.split's ValueError, as CPython's."""

import string


def main() -> None:
    print(string.capwords("a b", ""))


if __name__ == "__main__":
    main()
