from typing import Protocol
class Named(Protocol):
    def name(self) -> str: ...
def hello(x: Named) -> str:
    return "hello " + x.name()
