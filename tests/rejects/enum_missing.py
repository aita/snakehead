# error: 9:5: _missing_ in an Enum is not supported yet
from enum import Enum


class A(Enum):
    X = 1

    @classmethod
    def _missing_(cls, value: object) -> object:
        return A.X


print(A(3))
