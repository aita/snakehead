# error: 10:5: _missing_ in an Enum is not supported yet
# snakehead: dynamic
from enum import Enum


class A(Enum):
    X = 1

    @classmethod
    def _missing_(cls, value):
        return A.X


print(A(3))
