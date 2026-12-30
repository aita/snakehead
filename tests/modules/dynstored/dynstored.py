# SPDX-License-Identifier: MIT
"""A method that dynamic code of another module stores over, called by dynamic code and by typed code."""
from stores import A, change
from below import B, Named, Odd, show
from plain import Shape


class T(A):
    def twice(self) -> str:
        return self.run(1) + self.run(2)


class U(A):
    def run(self, x: int) -> str:
        return "U.run"

    def up(self) -> str:
        return super().run(1)


def names(s: Shape) -> None:
    print(s.name(), s.show())


def go(a: A) -> None:
    print(a.run(1))
    print(a.calls())


a = A()
go(a)
change(a)
go(a)
show(a)
show(A())
show(B())
t = T()
print(t.twice(), t.run(3))
change(t)
print(t.twice(), t.run(3), t.calls())
u = U()
change(u)
print(u.run(1), u.up(), u.calls())
names(Shape())
names(Named())
names(Odd())
