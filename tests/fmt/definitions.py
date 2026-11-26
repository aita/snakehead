"""Decorators, definitions, long signatures, return annotations, stubs, overloads."""
from dataclasses import dataclass
from typing import overload
@dataclass
class Point:
    x: int
    y: int
@dataclass(frozen=True, order=True)

class Frozen:
    '''A docstring with single quotes.'''
    value: int = 0
class Empty: ...
class AlsoEmpty():
    pass
@overload
def pick(x: int) -> int: ...
@overload
def pick(x: str) -> str: ...
def pick(x: int | str) -> int | str:
    return x
def long_signature(first_parameter: int, second_parameter: str, third_parameter: float = 1.0) -> None:
    pass
def longer_signature(first_parameter: int, second_parameter: str, third_parameter: float, fourth: list[int]) -> dict[str, int]:
    return {}
def single_long_parameter(a_single_parameter_with_a_very_long_name_that_goes_on: int = 10000) -> int:
    return 0
def positional(a, b, /, c, *, d, e=1, **rest): pass
def magic(a, b,): pass
class Base:
    def method(self) -> None:

        """Docstring after a blank line."""

        self.value = 1
    @property
    def value_property(self) -> int:
        return 1
    @staticmethod
    def helper(*args: int, **kwargs: str) -> None: ...
    class Nested:
        pass
    def after_nested(self) -> None:
        def inner() -> None:
            pass
        return None
def outer() -> None:
    if True:
        def conditional() -> None:
            pass
    value = 1
async def coroutine() -> None:
    await something()
