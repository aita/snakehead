# snakehead: mode=python
"""What dynamic_module_value.py passes about as a value."""
import math
count = 0
_hidden = 1


class Box:
    def __init__(self, v=2):
        self.v = v


def bump(by=1, *, twice=False):
    global count
    count += by * (2 if twice else 1)
    return count


def gen():
    yield 1
    yield 2
