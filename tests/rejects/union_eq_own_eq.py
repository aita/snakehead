# error: 20:12: == on A | B is not supported yet: A has an __eq__ of its own, which CPython calls with a value of another member
# SPDX-License-Identifier: MIT


class A:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return True


class B:
    def __init__(self, x: int) -> None:
        self.x = x


def same(a: A | B, b: A | B) -> bool:
    # A(1) == B(1) is A.__eq__(B(1)) under CPython: True
    return a == b


print(same(A(1), B(1)))
