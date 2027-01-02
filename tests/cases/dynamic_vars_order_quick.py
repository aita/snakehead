# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An __init__ of a class whose objects may lack fields, called with dynamic values: vars() gives the
fields in the order in which they were first set."""
from dataclasses import dataclass, field
from typing import Any


@dataclass
class Point:
    w: int = field(init=False, default=0)
    y: int = 2
    tags: int = field(default_factory=lambda: 5)


class Some(Point):
    def __init__(self, go: Any, x: Any) -> None:
        self.s: Any = 1
        if go:
            super().__init__(x)


def names(p):
    out = []
    for k, v in vars(p).items():
        out.append(k)
    return out


def main():
    b = Some(True, 3)
    e = Some(False, 0)
    print(names(b), names(e))
    setattr(e, ['w'][0], 1)
    print(names(b), names(e), e.w, hasattr(e, 'y'))


if __name__ == '__main__':
    main()
