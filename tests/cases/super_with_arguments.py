# SPDX-License-Identifier: MIT
"""super(C, self) in a method of C: super()."""
class S:
    def __init__(self, a: int) -> None:
        self.a = a

    def name(self) -> str:
        return "S"


class T(S):
    def __init__(self, a: int, b: int) -> None:
        super(T, self).__init__(a)
        self.b = b

    def name(self) -> str:
        return super(T, self).name() + "T"


class U(T):
    def name(self) -> str:
        return super(U, self).name() + "U"


print(U(1, 2).name(), U(1, 2).a)
