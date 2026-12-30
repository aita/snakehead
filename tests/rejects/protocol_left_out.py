# error: 13:7: C cannot be made: it has no m of its own, which the Protocol P among its bases leaves without a body (as mypy; CPython makes the object, whose m gives None)
from typing import Protocol


class P(Protocol):
    def m(self) -> int: ...


class C(P):
    pass


print(C().m() + 1)
