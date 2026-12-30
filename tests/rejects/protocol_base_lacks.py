# error: 14:7: F cannot be made: it has no read of its own, which the Protocol R among its bases leaves without a body
from typing import Protocol


class R(Protocol):
    def read(self) -> str: ...


class F(R):
    def red(self) -> str:
        return ""


print(F().red())
