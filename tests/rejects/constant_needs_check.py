# error: 7:15: this constant is not supported yet: it needs a check when it is made
import math
from typing import Final

from snakehead.types import f32

HALF: Final = f32(math.pi / 2.0)


def main() -> None:
    print(HALF)


if __name__ == "__main__":
    main()
