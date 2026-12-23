"""Decorators of classes, which keep the class: a registry filled at each class statement, of type[T]
and type[Base], with arguments, in a stack, and beside @dataclass."""

from collections.abc import Callable
from dataclasses import dataclass


class Base:
    def hi(self) -> str:
        return "base"


registry: dict[str, type[Base]] = {}
order: list[str] = []


def register[T: Base](cls: type[T]) -> type[T]:
    registry[cls.__name__] = cls
    return cls


def tagged(tag: str) -> Callable[[type[Base]], type[Base]]:
    order.append("make " + tag)

    def deco(cls: type[Base]) -> type[Base]:
        order.append(tag + " " + cls.__name__)
        return cls

    return deco


def plain(cls: type[Base]) -> type[Base]:
    order.append("plain " + cls.__name__)
    return cls


@register
@plain
class A(Base):
    def hi(self) -> str:
        return "a"


@register
class B(Base):
    pass


def named[T](cls: type[T]) -> type[T]:
    order.append(cls.__name__)
    return cls


@named
@dataclass
class P:
    x: int = 1


@tagged("t")
@tagged("u")
class Q(Base):
    pass


print(sorted(registry), [registry[k]().hi() for k in sorted(registry)], order)
print(A().hi(), P(2), P().x)
