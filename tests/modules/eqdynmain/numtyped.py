# SPDX-License-Identifier: MIT
class Num:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if isinstance(other, Num):
            return self.n == other.n
        if isinstance(other, (int, float)):
            return float(self.n) == float(other)
        return NotImplemented

    def __hash__(self) -> int:
        return hash(self.n)


class Sub(Num):
    pass
