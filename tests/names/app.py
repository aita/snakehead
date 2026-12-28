# SPDX-License-Identifier: MIT
"""One of each kind of thing, whose names tests/test_command_test.py asks for: those that CPython has are there, or refused"""
from dataclasses import dataclass, field
from enum import Enum

import shades


class Color(Enum):
    RED = 1
    BLUE = 2


class Plain:
    def __init__(self, n: int) -> None:
        self.n = n

    def push(self) -> int:
        return self.n


@dataclass
class Data:
    x: int = 1
    tags: list[str] = field(default_factory=list)


class Slotted:
    __slots__ = ("a", "unset")

    def __init__(self, a: int) -> None:
        self.a = a


class Derived(Slotted):
    pass


@dataclass(slots=True)
class Row:
    x: int = 1


class Bad(Exception):
    def __init__(self, code: int) -> None:
        super().__init__(code)
        self.code = code


def push(n: int) -> int:
    return n


def main() -> None:
    print(Slotted(1).a, Derived(1).a, Row().x, Plain(1).push(), Data(), Bad(1).code, push(1))
    shades.first()


if __name__ == "__main__":
    main()
