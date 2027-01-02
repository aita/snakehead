# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""o.step(f(o)) has looked step up before f runs, which stores another."""


class A:
    def step(self, k):
        return "method", k


def replace(o):
    o.step = lambda k: ("replaced", k)
    return 1


def f(o):
    return o.step(replace(o))


print(f([A(), "x"][0]))
