# error: 2:25: from lib.helpers import * binds double, which this module also defines (line 5)
from lib.helpers import *


def double(x: int) -> int:
    return x + x


def main() -> None:
    print(double(1))


if __name__ == "__main__":
    main()
