# error: 9:5: a member of an Enum with an __init__ is written as a literal here
# snakehead: dynamic
from enum import Enum

V = (1, 2)


class A(Enum):
    X = V

    def __init__(self, a, b):
        self.a = a


print(A.X)
