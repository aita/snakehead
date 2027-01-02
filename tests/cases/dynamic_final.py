# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Final and @final hold no one to anything in python mode, as in CPython; frozen does."""
from dataclasses import FrozenInstanceError, dataclass
from typing import Final, final

LIMIT: Final = 3
LIMIT = LIMIT + 1


class C:
    K: Final = 1
    Z: Final[int] = 2

    def __init__(self):
        self.q: Final = 3


@final
class D:
    @final
    def m(self):
        return 1


class E(D):
    def m(self):
        return super().m() + 1


@dataclass
class P:
    x: Final[int] = 1
    y: Final = "a"


@dataclass(frozen=True)
class F:
    x: int = 1


c = C()
c.q = 5
C.K = 7
print(LIMIT, c.q, C.K, c.K, c.Z, E().m())
p = P(2)
p.x = "b"
p.y = 4
print(p, P())
try:
    F().x = 2
except FrozenInstanceError as e:
    print("frozen", e)
