# error: 10:19: astuple() of a A, a class with subclasses, is not supported yet
from dataclasses import dataclass

from lib.below_dataclass import A, d


@dataclass
class B(A):
    m: int


d(B(1, 2))
