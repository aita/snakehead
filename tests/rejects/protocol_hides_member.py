# error: 22:13: a value held as the Protocol Named where A | Named is expected is not supported yet: it may be a A, which isinstance() would not see
# SPDX-License-Identifier: MIT
from typing import Protocol


class Named(Protocol):
    def name(self) -> str: ...


class A:
    def name(self) -> str:
        return "a"


def f(x: Named | A) -> bool:
    return isinstance(x, A)


held: list[Named] = [A()]
for p in held:
    # an A: True under CPython
    print(f(p))
