# error: 6:5: invalid enum member name(s) 'mro' (CPython raises ValueError)
from enum import Enum


class A(Enum):
    mro = 1


print(A.mro)
