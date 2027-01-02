# snakehead: mode=python
"""import dataclasses and import typing in dynamic code, their names read of the modules."""
import dataclasses, enum, typing, abc
@dataclasses.dataclass(frozen=True)
class J:
    a: object
    t: object = None
def f(x): return x.t
class E(enum.Enum): A = 1
class I(enum.IntEnum): B = 2
class S(abc.ABC):
    @abc.abstractmethod
    def f(self): ...
class T(S):
    def f(self) -> "typing.Any": return 3
x = 1; x = "a"
print(J(1), J("a"), E.A, I.B + 1, T().f(), f(J(5)))
