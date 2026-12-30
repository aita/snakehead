# error: 12:5: the field size of Q has the name of a method of its base class P (line 6): not supported yet, give one of them another name
from dataclasses import dataclass


class P:
    def size(self) -> int:
        return 1


@dataclass
class Q(P):
    size: int = 5


print(Q().size)
