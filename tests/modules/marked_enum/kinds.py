"""An Enum of a module that the project file marks as dynamic code, and that is not checked as an ordinary one."""

from enum import Enum


class Kind(Enum):
    DEBIT = -1
    CREDIT = 1

    @property
    def sign(self):
        return self.value


class Entry:
    def __init__(self, name: str, kind: Kind):
        self.name = name
        self.kind = kind


def entry(name, kind):
    return Entry(name, Kind[kind])
