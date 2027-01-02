# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A display in what a parameter with a hint is given: the hint says nothing of what a comprehension goes over, nor of the items of a display
inside another expression, so True beside an object there is no value that is not what the hint says."""
import functools
import operator


class Less:
    def __init__(self, x):
        self.x = x

    def __sub__(self, o):
        return Less(o if self.x else self.x)

    def __repr__(self):
        return f"Less({self.x!r})"


print((Less(1) - "a").x)
print(functools.reduce(operator.sub, [q for q in [Less(1), True]]).x)
print(functools.reduce(operator.sub, [[Less(1), True][0], True]).x)
print(list(enumerate([q for q in [Less(1), 2, "a"]])))
print(list(zip([p for p in [Less(1), None]], [[Less(4), True], "b"])))
