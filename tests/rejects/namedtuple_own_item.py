# error: 9:5: a NamedTuple's own __getitem__ is not supported yet: its length, items and truth are the tuple's it is
from typing import NamedTuple


class V(NamedTuple):
    a: int
    b: int

    def __getitem__(self, i: object) -> int:
        return 7


print(V(1, 2)[0])
