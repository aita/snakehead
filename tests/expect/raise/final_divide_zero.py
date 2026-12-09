# expect: ZeroDivisionError: division by zero
# expect-line: 10
# expect-cpython: ZeroDivisionError
"""A Final whose constant value always raises: it is computed when the module is
initialised and raises there, as in CPython, with an always-raises warning.
It was a compile error that said the expression did not fold."""
from typing import Final

print("top")
N: Final = 1 // 0


def main() -> None:
    print(N)


if __name__ == "__main__":
    main()
