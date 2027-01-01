# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Flags and Enums where a hint names them, and what a class of them is asked
from __future__ import annotations
import enum
from enum import Enum, Flag, IntFlag, IntEnum, auto
from dataclasses import dataclass, field
class Perm(Flag):
    R = auto()
    W = auto()
    def label(self) -> str:
        return (self.name or "none").lower()
class Color(Enum):
    RED = 1
    BLUE = 2
    @classmethod
    def parse(cls, s: str) -> Color:
        return cls[s.upper()]
    @property
    def other(self) -> Color:
        return Color.BLUE if self is Color.RED else Color.RED
@dataclass
class File:
    name: str
    perm: Perm = Perm.R | Perm.W
    color: Color = Color.RED
    tags: dict[Color, int] = field(default_factory=dict)
def both(p: Perm, q: Perm) -> Perm:
    return p | q
def can(p: Perm, what: Perm = Perm.R) -> bool:
    return bool(p & what)
f = File("a")
print(f, f.perm.label(), both(Perm.R, Perm.W), can(f.perm), can(Perm.W), f == File("a"))
f.perm &= ~Perm.W
f.tags[Color.parse("blue")] = 3
print(f, Color.RED.other, f.tags[Color.BLUE])
d: dict[Perm, str] = {Perm.R: "r", Perm.R | Perm.W: "rw"}
print(d[both(Perm.W, Perm.R)])
for p in Perm: print(p, p.label(), p in f.perm)
class Op(Enum):
    ADD = "+"
    SUB = "-"
    def __call__(self, a, b):
        return a + b if self is Op.ADD else a - b
print(Op.ADD(1, 2), Op("-")(5, 3))
print({c: c.value for c in Color}, set(Color) == {Color.RED, Color.BLUE}, Color.RED in {Color.RED})
print(isinstance(Color.RED, enum.Enum), issubclass(Perm, enum.Enum), type(Perm.R | Perm.W) is Perm)
class Level(IntEnum):
    DEBUG = 10
    INFO = 20
def at(l: Level) -> str:
    return "low" if l < Level.INFO else "high"
print(at(Level.DEBUG), at(Level(20)), [x for x in Level if x >= Level.INFO], range(Level.DEBUG)[-1])
