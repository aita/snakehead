# SPDX-License-Identifier: MIT
# n() * xs calls n() first, xs * n() reads xs first
class Box:
    def __init__(self) -> None:
        self.xs = [1]
        self.s = "a"
        self.b = b"x"

    def n(self) -> int:
        self.xs = self.xs + [0]
        self.s += "b"
        self.b += b"y"
        return 2


b = Box()
print(b.n() * b.xs, b.xs * b.n(), b.xs)
print(b.n() * b.s, b.s * b.n(), b.s)
print(b.n() * b.b, b.b * b.n(), b.b)
xs = [5]
b.n()
print(b.n() * xs, b.n() * "z", b.n() * [b.n()], [b.n()] * b.n(), len(b.xs))
