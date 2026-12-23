"""A plain subclass of a dataclass whose field has a default_factory: made by the __init__ it
inherits."""

from dataclasses import dataclass, field


@dataclass
class A:
    x: int = 0
    s: list[int] = field(default_factory=list)


class S(A):
    pass


class T(S):
    def total(self) -> int:
        return self.x + sum(self.s)


@dataclass
class U(T):
    d: dict[str, int] = field(default_factory=dict)


s = S(2)
s.s.append(4)
print(s, S(3), T(5, [1, 2]).total(), U(1), T().s == S().s)
