# error: 18:1: Other does not conform to the Protocol Greeter: the default value of name in its method greet is not Greeter's, which a call through Greeter gives
from typing import Protocol


class Greeter(Protocol):
    def greet(self, name: str = "you") -> str: ...


class Other:
    def greet(self, name: str = "me") -> str:
        return name


def f(g: Greeter) -> None:
    print(g.greet())


f(Other())
