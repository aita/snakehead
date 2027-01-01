# error: 8:15: super().__new__() is Enum's own, which looks a member up (CPython raises an error here): make the object with object.__new__(cls)
# snakehead: mode=python
from enum import Enum


class A(Enum):
    def __new__(cls, value):
        obj = super().__new__(cls)
        obj._value_ = value
        return obj

    X = 1


print(A.X)
