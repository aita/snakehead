# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""isinstance() with a @runtime_checkable Protocol: a method that is None there is none, a field that is None is one."""
from typing import Protocol, runtime_checkable


@runtime_checkable
class Goes(Protocol):
    def go(self): ...


@runtime_checkable
class Sized(Goes, Protocol):
    size: int


class No:
    go = None


class Yes:
    size = None

    def go(self):
        return 1


class Below(Yes):
    go = None


n, y, b = No(), Yes(), Below()
print(isinstance(n, Goes), isinstance(y, Goes), isinstance(b, Goes))
print(isinstance(n, Sized), isinstance(y, Sized), isinstance(b, Sized))
print([isinstance(x, p) for x in (n, y, b) for p in (Goes, Sized)])
