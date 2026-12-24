# error: 6:33: a Protocol's default value is written out here, as a call through the Protocol gives it: not `...`
from typing import Protocol


class Greeter(Protocol):
    def greet(self, name: str = ...) -> str: ...


class Other:
    def greet(self, name: str = "me") -> str:
        return name


def f(g: Greeter) -> None:
    print(g.greet())


f(Other())
