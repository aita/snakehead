# snakehead: mode=python
# expect: member order does not match _order_:
# expect-cpython: TypeError
# expect-cpython-line: any
"""An _order_ that is not the members' own: a TypeError where the class is made."""
from enum import Enum


class A(Enum):
    _order_ = "x y"
    y = 1
    x = 2


print("not here")
