# SPDX-License-Identifier: MIT
"""pprint from typed code: nested containers laid out to a width (CPython's own tests of it are run
by tests/cpython_lib_test.py)."""
from pprint import PrettyPrinter, isreadable, pformat, pp, pprint
from typing import Any


class Lines:
    """A stream of its own"""

    def __init__(self) -> None:
        self.parts: list[str] = []

    def write(self, text: str) -> int:
        self.parts.append(text)
        return len(text)


def main() -> None:
    numbers: list[Any] = [x * 1111 for x in range(20)]
    data: dict[str, Any] = {
        "numbers": numbers,
        "text": "the quick brown fox jumped over the lazy dog " * 4,
        "a": {"nested": [1, 2.5, None, True], "empty": [], "long": "x" * 90},
    }
    pprint(data)
    pp(data, width=40, compact=True)
    pprint(data, depth=1, indent=4, width=30)
    print(pformat([1, "a", None]), pformat(1234567, underscore_numbers=True), isreadable(numbers))
    out = Lines()
    PrettyPrinter(width=20, stream=out).pprint(["one", "two", "three", "four"])
    print(len(out.parts), "".join(out.parts), end="")
    for word in ["", "short", "two\nlines\nhere"]:
        print(pformat(word, width=10))


if __name__ == "__main__":
    main()
