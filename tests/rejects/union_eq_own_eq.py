# error: 23:12: != of B and A asks A.__eq__, which is not known to answer NotImplemented or False for a value of another type: not supported yet (begin it with `if not isinstance(other, A): return NotImplemented`)
# SPDX-License-Identifier: MIT


class A:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return True

    def __ne__(self, other: object) -> bool:
        return False


class B:
    def __init__(self, x: int) -> None:
        self.x = x


def same(a: A | B, b: A | B) -> bool:
    # A(1) != B(1) is A.__ne__(B(1)) under CPython: False
    return a != b


print(same(A(1), B(1)))
