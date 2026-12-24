"""A union with a Protocol: a value held as the Protocol, and a Protocol parameter's, narrowed back."""

from typing import Protocol


class Named(Protocol):
    def name(self) -> str: ...


class A:
    def name(self) -> str:
        return "a"


class B:
    def name(self) -> str:
        return "b"


class Plain:
    pass


def f(x: Named | Plain | int | None) -> str:
    if x is None:
        return "None"
    if isinstance(x, int):
        return "int"
    if isinstance(x, Plain):
        return "Plain"
    return x.name()


def g(p: Named) -> str:
    return f(p)


def h(x: Named | int) -> str:
    return f(x)


held: list[Named] = [A(), B()]
for p in held:
    print(f(p), g(p), h(p))
print(g(A()), g(B()), f(Plain()), f(1), f(None), h(2))
