# snakehead: mode=python
# expect: ValueError: mutable default <class '__main__.NoHash'> for field a is not allowed: use default_factory
# expect-cpython: ValueError
"""A computed default value of a dataclass whose class has no hash: the class statement is an error, as in CPython."""
from dataclasses import dataclass


class NoHash:
    def __eq__(self, other: object) -> bool:
        return self is other


@dataclass
class A:
    a: object = NoHash()


print("not here")
