# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A built-in as a default value of a parameter, with a hint and without one."""
from collections.abc import Callable


def f(kind: Callable[[int], float] = float):
    return kind(3)


def g(kind=str, xs=[1]):
    return kind(3), xs


print(f(), g(), g(float))
