# SPDX-License-Identifier: MIT
"""A method that dynamic code of another module stores over, called by dynamic code and by typed code."""
from stores import A, change
from below import B, show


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
