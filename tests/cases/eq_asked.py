# SPDX-License-Identifier: MIT
# == and != of an object whose __eq__ answers for a value of another type: asked in CPython's order, on either side
class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        print("eq", end=" ")
        if isinstance(other, V):
            return self.n == other.n
        if isinstance(other, int):
            return self.n == other
        if isinstance(other, float):
            return float(self.n) == other
        return NotImplemented

    def __hash__(self) -> int:
        return hash(self.n)


v = V(1)
print(
    v == 1,
    1 == v,
    v != 1,
    2 != v,
    v == 1.5,
    1.0 == v,
    v == True,
    True == v,
    v == "a",
    "a" == v,
    v != "a",
    v == None,
)
