# error: 6:1: an Enum with another base class is not supported yet
# snakehead: mode=python
from enum import Enum


class F(float, Enum):
    PI = 3.14


print(F.PI + 1)
