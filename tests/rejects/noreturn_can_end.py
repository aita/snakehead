# error: 6:1: Implicit return in function which does not return: stop can reach its end
import sys
from typing import NoReturn


def stop(code: int) -> NoReturn:
    if code != 0:
        sys.exit(code)


stop(1)
