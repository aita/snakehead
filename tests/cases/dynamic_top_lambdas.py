# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Lambdas in a loop of the module's top whose types the inference finds only in a later round
from typing import Any


class C:
    def go(self, n: Any) -> Any:
        return ("C", n)


class D:
    def ho(self, n):
        return call(self, n)

    def last(self, n):
        return ("D", n)


def call(o, n):
    return o.last(n + 1)


for t in [lambda: C().go(0), lambda: D().ho(0)]:
    print(t())
