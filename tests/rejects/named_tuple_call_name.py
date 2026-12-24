# error: 4:16: NamedTuple("Q", ...) is assigned to P: a type checker wants the same name
from typing import NamedTuple

P = NamedTuple("Q", [("x", int)])
print(P(1))
