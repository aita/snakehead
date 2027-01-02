# error: 10:9: <enum 'B'> cannot extend <enum 'A'>
# snakehead: mode=python
from enum import Enum


class A(Enum):
    X = 1


class B(A):
    Y = 2


print(B.Y)
