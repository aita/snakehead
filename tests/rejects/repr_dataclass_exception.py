# error: 14:7: repr() of Below, an exception class made by @dataclass, is not supported yet
from dataclasses import dataclass


@dataclass
class Ex(Exception):
    code: int


class Below(Ex):
    pass


print(repr(Below(1)))
