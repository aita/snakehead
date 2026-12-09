# expect: ValueError: negative shift count
# expect-line: 8
# expect-cpython: ValueError
"""A Final whose constant value is a negative shift: computed when the module is
initialised, and so is a Final that names it."""
from typing import Final

N: Final = 1 << -1
M: Final = N + 1


def main() -> None:
    print(N, M)


if __name__ == "__main__":
    main()
