# error: 11:16: super().m of P's: the Protocol leaves it without a body, so there is nothing to call (mypy: unsafe; CPython gives None)
from typing import Protocol


class P(Protocol):
    def m(self) -> int: ...


class C(P):
    def m(self) -> int:
        return super().m()


print(C().m() + 1)
