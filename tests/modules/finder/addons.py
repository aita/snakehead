"""Plugins in a module of their own, found by name with reflect.find_type."""
from dataclasses import dataclass


class Plugin:
    def __init__(self, n: int) -> None:
        self.n = n

    def run(self) -> str:
        return "plugin " + str(self.n)


class Upper(Plugin):
    def run(self) -> str:
        return "UPPER " + str(self.n)

    def shout(self, word: str) -> str:
        return word.upper()


@dataclass
class Settings:
    level: int = 1


DEFAULT = 2
