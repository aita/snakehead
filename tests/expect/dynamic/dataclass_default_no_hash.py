# snakehead: dynamic
# expect: ValueError: mutable default <class '__main__.NoHash'> for field a is not allowed: use default_factory
# expect-cpython: ValueError
# expect-cpython-line: any
"""A computed default value of a dataclass whose class has no hash: the class statement is an error, as in CPython."""
from dataclasses import dataclass


class NoHash:
    __hash__ = None


@dataclass
class A:
    a: object = NoHash()


print("not here")
