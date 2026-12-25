# error: 8:5: a class defined inside the body of an Enum is not supported yet: define it in the module
from enum import Enum


class A(Enum):
    X = 1

    class B:
        pass


print(A.X)
