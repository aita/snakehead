# expect: ValueError: negative shift count
# expect-cpython: ValueError
import sys
from typing import Final

M32: Final = 0xFFFFFFFF


def main() -> None:
    n = len(sys.argv) - 2
    x = 12345
    print((x << n) & M32)


if __name__ == "__main__":
    main()
