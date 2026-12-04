# error: 4:1: from __future__ imports must occur at the beginning of the file
"""CPython's SyntaxError: a __future__ import after another statement."""
import math
from __future__ import annotations


def main() -> None:
    print(math.pi)


if __name__ == "__main__":
    main()
