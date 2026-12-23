# SPDX-License-Identifier: MIT
"""The operators of a frozen dataclass beyond + - * /: @ // % ** & | ^ << >>, in place and reflected."""

from dataclasses import dataclass


@dataclass(frozen=True)
class M:
    x: float

    def __matmul__(self, o: "M") -> "M":
        return M(self.x * o.x)

    def __mul__(self, o: "M") -> "M":
        return M(self.x + o.x)

    def __floordiv__(self, k: float) -> "M":
        return M(self.x // k)

    def __mod__(self, k: float) -> float:
        return self.x % k

    def __pow__(self, k: int) -> "M":
        return M(self.x**k)

    def __and__(self, o: "M") -> bool:
        return self.x > 0 and o.x > 0

    def __or__(self, o: "M") -> bool:
        return self.x > 0 or o.x > 0

    def __xor__(self, o: "M") -> bool:
        return (self.x > 0) != (o.x > 0)

    def __lshift__(self, k: int) -> "M":
        return M(self.x * 2**k)

    def __rshift__(self, k: int) -> "M":
        return M(self.x / 2**k)

    def __rmatmul__(self, k: float) -> "M":
        return M(k * self.x)

    def __radd__(self, k: float) -> "M":
        return M(k + self.x)


class Holder:
    def __init__(self) -> None:
        self.m = M(3.0)
        self.ms = [M(1.0), M(2.0)]


def main() -> None:
    a, b = M(2.0), M(5.0)
    print(a @ b, a * b, b // 2.0, b % 3.0, a**3, a & b, a | b, a ^ b, a << 3, b >> 1)
    a @= b
    a <<= 1
    print(a, 3.0 @ b, 1.5 + b, a @ b @ b)
    h = Holder()
    h.m @= b
    h.ms[1] @= h.m
    print(h.m, h.ms, (h.m @ M(2.0)).x)


main()
