# error: 7:5: an Enum's member called name is not supported in dynamic code yet
# snakehead: mode=python
from enum import Enum


class A(Enum):
    name = 1
    other = 2


print([A.name, "a", 1])
print(A.other.value, A.other)
