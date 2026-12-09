# expect: TypeError: cannot answer for 'args': 'Problem' is not a closed class (SPEC.md 4.3)
# expect-line: 20
"""SPEC.md 4.3 row 14 for getattr() with a default (review): a name a class that is not
closed may have is neither the default nor CPython's AttributeError (which a three-argument
getattr() never raises) but a TypeError that says it cannot answer; a name its own table lists is
read, and an absent name of a closed class gives the default."""
from typing import Any


class Problem(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


def main() -> None:
    p = Problem(3)
    missing: Any = "none"
    for name in ["code", "args"]:
        v: Any = getattr(p, name, missing)
        print(name, isinstance(v, int))


if __name__ == "__main__":
    main()
