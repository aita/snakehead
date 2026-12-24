# expect: TypeError: snakehead.narrow(int, x) of a bool: an int cannot hold a bool here
"""snakehead.narrow(int, x) of an Any holding a bool (C6, SPEC.md 3.4): CPython gives the bool
back (a bool is an int); compiled code cannot hold it in an int and raises TypeError instead, as
reading a bool narrowed to int out of an Any does."""
from typing import Any

from snakehead.types import narrow


def main() -> None:
    v: Any = True
    print(narrow(int, v) + 1)


main()
