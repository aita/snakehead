# error: 5:1: Cannot assign to final name "i"
from typing import Final

i: Final[list[int]] = [1]
for i in [[2], [3]]:
    print(i)
