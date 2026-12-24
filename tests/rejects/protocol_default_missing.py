# error: 18:1: Other does not conform to the Protocol Greeter: the parameter name of its method greet has no default value, where Greeter's name has one
from typing import Protocol


class Greeter(Protocol):
    def greet(self, name: str = "you") -> str: ...


class Other:
    def greet(self, name: str) -> str:
        return name


def f(g: Greeter) -> None:
    print(g.greet())


f(Other())
