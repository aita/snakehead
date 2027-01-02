# SPDX-License-Identifier: MIT
# snakehead: mode=python
# vars() of an object whose class may lack fields, one of them an `int | None`: in the order in which they were first set.
from dataclasses import dataclass, field
from typing import Any


@dataclass
class Point:
    w: int = field(init=False, default=0)
    y: int | None


class Some(Point):
    def __init__(self, go: Any, x: Any) -> None:
        self.s: Any = 1
        if go:
            super().__init__(x)


for b in (Some(True, 3), Some(True, None), Some(False, 0)):
    print(vars(b), [k for k, v in vars(b).items()])
