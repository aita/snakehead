# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class has the methods that isinstance() of a Protocol that is a value looks for, though nothing calls them."""
from typing import Protocol, runtime_checkable


@runtime_checkable
class Goes(Protocol):
    def go(self) -> int: ...
    def stop(self) -> int: ...


class Runner:
    def go(self):
        return 1

    def stop(self):
        return 0


class Half:
    def go(self):
        return 1


ps = [Goes, int]
for v in (Runner(), Half(), 3):
    print([isinstance(v, p) for p in ps])
