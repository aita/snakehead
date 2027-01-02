# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A generic class in dynamic code: it is a template, and only its uses are classes.
from typing import Any


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v

    def get(self) -> T:
        return self.v


def second(box: Box[Any], y: Any) -> Any:
    return y


def inside(box: Box[Any]) -> Any:
    return box.get()


print(second(Box(1), 2), inside(Box("text")), Box(3).get() + 1)
