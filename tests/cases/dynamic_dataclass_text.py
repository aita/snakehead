# snakehead: mode=python
"""print(), str(), repr() and an f-string of a dataclass with a field of any type, alone in a program whose types are known."""
from dataclasses import dataclass
@dataclass
class J:
    a: object
print(J(1), J("a"))
@dataclass(frozen=True)
class K:
    a: object
print(K(1))
print(f"{K(1)}", str(K(2)), repr(K(3)))
print([K(1)], (K("a"), 2), {"k": K(None)}, [J([1])], f"{[J(1)]}")
