# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""isinstance() with a Protocol that another one's class has the special method of, by deriving from it."""
from typing import Protocol, runtime_checkable


@runtime_checkable
class SupportsInt(Protocol):
    def __int__(self) -> int: ...


@runtime_checkable
class SupportsIntAndX(Protocol):
    x: int

    def __int__(self) -> int: ...


@runtime_checkable
class Sized(Protocol):
    def __len__(self) -> int: ...


class ByBoth(SupportsIntAndX):
    def __init__(self):
        self.x = 42


class Below(ByBoth):
    pass


class ByInt(SupportsInt):
    pass


class Own:
    def __int__(self):
        return 1


class Empty:
    pass


values = [ByBoth(), Below(), ByInt(), Own(), Empty(), "s"]
for v in values:
    print(type(v).__name__, isinstance(v, SupportsInt), isinstance(v, SupportsIntAndX), isinstance(v, Sized), isinstance(v, (Sized, SupportsInt)))
for p in (SupportsInt, SupportsIntAndX, Sized):
    print(p.__name__, [isinstance(v, p) for v in values])
