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


class Bad(Exception):
    def __init__(self, code: int) -> None:
        super().__init__(code)
        self.code = code


def push(n: int) -> int:
    return n


def main() -> None:
    print(Plain(1).push(), Data(), Bad(1).code, push(1))
    shades.first()


if __name__ == "__main__":
    main()
