# error: 11:17: __new__ here is not supported yet: only in classes of a module's top without a decorator or an argument of the class statement, whose bases are of the same module
# SPDX-License-Identifier: MIT
# snakehead: mode=python
from dataclasses import dataclass


@dataclass
class P:
    x: int

    def __new__(cls, x):
        return super().__new__(cls)


print(P(1))
