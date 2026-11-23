# error: 6:15: this constant is not supported yet: it needs a check when it is made
from typing import Final

from snakehead import f32

HALF: Final = f32(1.0 / 2.0)


def main() -> None:
    print(HALF)


if __name__ == "__main__":
    main()
