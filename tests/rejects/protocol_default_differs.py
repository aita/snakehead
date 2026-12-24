# error: 15:11: this call through Greeter.greet gives its default value of name, where Other.greet, which it may call, has another (CPython gives the object's class's): give the argument here, or write the same default value there
from typing import Protocol


class Greeter(Protocol):
    def greet(self, name: str = "you") -> str: ...


class Other:
    def greet(self, name: str = "me") -> str:
        return name


def f(g: Greeter) -> None:
    print(g.greet())


f(Other())
