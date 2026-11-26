# expect: TypeError: a bool narrowed to int by isinstance(): test isinstance(x, bool) first
"""isinstance(True, int) holds, as in CPython, but read as an int the value would print as 1
where CPython prints True: a fault (COMPILER.md, Any)."""
from typing import Any


def show(v: Any) -> None:
    if isinstance(v, int):
        print(v)


def main() -> None:
    show(1)
    show(True)


if __name__ == "__main__":
    main()
