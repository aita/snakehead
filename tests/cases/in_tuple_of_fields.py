# SPDX-License-Identifier: MIT
"""`x in (o.f,)`: one object is in it whatever == says of it, as in every container."""


class Never:
    def __eq__(self, o: object) -> bool:
        return False

    def __hash__(self) -> int:
        return 1


class H:
    def __init__(self, a: float, b: float, o: Never) -> None:
        self.a = a
        self.b = b
        self.o = o

    def one(self, p: Never) -> None:
        print(self.a in (self.b,), self.a not in (self.b, self.a), p in (self.o,))


n = float("nan")
o = Never()
H(n, n, o).one(o)
H(1.0, 2.0, o).one(Never())
