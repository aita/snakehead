# error: 13:7: != on P, a NamedTuple with its own __eq__ and no __ne__, is not supported
# A tuple's != compares the items: CPython does not call the __eq__ written below.
from typing import NamedTuple


class P(NamedTuple):
    x: int

    def __eq__(self, o: object) -> bool:
        return False


print(P(1) != P(1))
