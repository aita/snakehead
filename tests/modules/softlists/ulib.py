# SPDX-License-Identifier: MIT
"""Typed functions that take lists, for unions.py."""


class Base:
    def name(self) -> str:
        return "base"


class Derived(Base):
    def name(self) -> str:
        return "derived"


class Group:
    def __init__(self, all: list[Base]) -> None:
        self.all = all

    def names(self) -> list[str]:
        return [x.name() for x in self.all]


class Floats:
    def __init__(self, all: list[float]) -> None:
        self.all = all
