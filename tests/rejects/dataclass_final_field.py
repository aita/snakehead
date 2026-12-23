# error: 10:5: K: Final of a dataclass is a field to dataclasses: not supported yet; write ClassVar[Final[...]] for a constant of the class
"""dataclasses takes `K: Final = 3` as a field."""
from dataclasses import dataclass
from typing import Final


@dataclass
class A:
    x: int
    K: Final = 3


print(A(1).K)
