# error: 6:19: a yield or await in a later operand of `and` (evaluated only sometimes) is not supported: compute it into a variable first
from collections.abc import Generator


def g(ready: bool) -> Generator[int, bool, None]:
    if ready and (yield 1):
        print("both")
