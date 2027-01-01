# error: 8:10: a method as an Enum's member (f) is not supported yet
# snakehead: mode=python
from enum import Enum, member


class A(Enum):
    X = 1
    @member
    def f(self):
        return 1


print(A.f)
