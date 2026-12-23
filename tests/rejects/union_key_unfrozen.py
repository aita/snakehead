# error: 17:13: dict keys must be int, float, str, bool, an Enum
# SPDX-License-Identifier: MIT
from dataclasses import dataclass


@dataclass(frozen=True)
class A:
    x: int


@dataclass
class B:
    x: int


# (CPython: TypeError: unhashable type: 'B')
names: dict[A | B, str] = {A(1): "a"}
print(names)
