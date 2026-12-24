# error: 6:5: a NamedTuple defined inside a class is not supported yet: define it in the module
from typing import NamedTuple


class A:
    class P(NamedTuple):
        x: int


print(A.P(1))
