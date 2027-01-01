# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What a type alias stands for is a hint: Callable in it is typing's, beside one that is read as a value."""
from collections.abc import Callable, Sequence

type Step = Callable[[int], int]
type Steps = Sequence[Step]


def over(s, x):
    return s(x)


def twice(f: Step, x):
    return f(f(x))


def kind(x):
    return "sequence" if isinstance(x, Sequence) else "other"


print(over(lambda x: x + 1, 3), twice(lambda x: x * 3, 2), kind([1]), kind(2))
