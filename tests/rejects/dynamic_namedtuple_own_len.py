# error: 10:5: a NamedTuple's own __len__ is not supported yet: its length, items and truth are the tuple's it is
# snakehead: mode=python
from typing import NamedTuple


class V(NamedTuple):
    a: int
    b: int

    def __len__(self):
        return 7


print(len(V(1, 2)))
