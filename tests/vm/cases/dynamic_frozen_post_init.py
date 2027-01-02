# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A frozen dataclass whose __post_init__ sets a field by object.__setattr__
from dataclasses import dataclass, InitVar, field
@dataclass(frozen=True)
class P:
    x: int
    k: InitVar[int] = 3
    t: tuple = field(init=False)
    def __post_init__(self, k): object.__setattr__(self, "t", (self.x, k))
print(P(1), P(1, k=4), P(1) == P(1), hash(P(1)) == hash(P(1)))
class T:
    def __setattr__(self, k, v): raise ValueError(k)
    def __getattribute__(self, k): 1 / 0
import traceback
try: T().x = 1
except ValueError as e: print([f.name for f in traceback.extract_tb(e.__traceback__)])
try: T().x
except ZeroDivisionError as e: print([f.name for f in traceback.extract_tb(e.__traceback__)])
T().y = 3
