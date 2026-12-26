# error: 9:9: F names the Protocol R among its bases and has not what it asks for: it has no method read
from typing import Protocol


class R(Protocol):
    def read(self) -> str: ...


class F(R):
    def red(self) -> str:
        return ""


print(F().red())
