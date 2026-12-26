# error: 9:5: S[int] is a Protocol: it cannot be made
from typing import Protocol


class S[T](Protocol):
    def get(self) -> T: ...


x = S[int]()
