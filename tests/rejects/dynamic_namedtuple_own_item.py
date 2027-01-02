# error: 10:5: a NamedTuple's own __getitem__ is not supported yet: its length, items and truth are the tuple's it is
# snakehead: mode=python
from typing import NamedTuple


class V(NamedTuple):
    a: int
    b: int

    def __getitem__(self, i):
        return 7


print(V(1, 2)[0:1])
