# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The untyped classes of tests/pickle_test.py's random graphs (tangles.py)"""


class Free:
    def __init__(self):
        self.a = None
        self.b = None
        self.c = None


class Tag:
    """A key"""

    def __init__(self, n):
        self.n = n

    def __hash__(self):
        return self.n

    def __eq__(self, other):
        return isinstance(other, Tag) and self.n == other.n
