# error: 17:1: A does not conform to the Protocol Runs: an object may have another value for its method run
from typing import Protocol

from lib.stores_computed import A, patch


class Runs(Protocol):
    def run(self) -> str: ...


def go(r: Runs) -> None:
    print(r.run())


a = A()
patch(a, "ru")
go(a)
