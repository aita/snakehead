# error: 14:7: Meter.whole does not take u8: with it its line 10 is an error: a u8 where an int is expected: write int(x) (CPython would keep the u8, whose arithmetic wraps)
from snakehead.types import Numeric, u8


class Meter[T: Numeric]:
    def __init__(self, x: T) -> None:
        self.x = x

    def whole(self) -> int:
        n: int = self.x + 1
        return n


print(Meter(u8(1)).x)
