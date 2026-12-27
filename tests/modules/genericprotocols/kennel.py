# SPDX-License-Identifier: MIT
from animals import Dog
from sources import Source


class Kennel:
    def __init__(self, name: str) -> None:
        self.dog = Dog(name)

    def get(self) -> Dog:
        return self.dog


def make(name: str) -> Source[Dog]:
    return Kennel(name)


def bark(s: Source[Dog]) -> str:
    return s.get().name + "!"
