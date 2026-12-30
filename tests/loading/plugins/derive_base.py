# SPDX-License-Identifier: MIT
"""Classes that derive_line.py derives from: of a loaded module, below nothing of the program's."""
from dataclasses import dataclass, field


class Outer:
    """A plugin's base."""
    registry = {}
    kind = "outer"

    def __init__(self, name, n=1):
        self.name = name
        self.n = n
        self.registry[name] = self

    def step(self, k):
        self.n += self.more(k)
        return self.n

    def more(self, k):
        return k

    @property
    def twice(self):
        return self.n * 2

    @staticmethod
    def unit():
        return "u"

    @classmethod
    def make(cls, name):
        return cls(name, 5)

    def __repr__(self):
        return f"<{type(self).__name__} {self.name} {self.n} {self.kind}>"


class Below(Outer):
    def more(self, k):
        return super().more(k) + 100


class Error(Exception):
    def __init__(self, code, text="?"):
        super().__init__(text)
        self.code = code


class NotFound(Error):
    pass


@dataclass
class Item:
    name: str
    tags: list = field(default_factory=list)
    price: float = 1.0

    def total(self):
        return self.price * 2


class Mixin:
    def hello(self):
        return "hello " + self.name

    def area(self):
        return super().area() + 0.25


def run(o):
    return o.step(2), isinstance(o, Outer), isinstance(o, Below), Outer.step(o, 1)


def guard(f):
    try:
        return f()
    except NotFound as e:
        return "not found", e.code, str(e)
    except (Error, KeyError) as e:
        return "error", type(e).__name__


def main():
    print(run(Outer("a")), run(Below("b")), Item("x"), Item("x") == Item("x"))
