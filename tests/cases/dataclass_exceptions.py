"""@dataclass exception classes, and one below: made by the generated __init__, equal field by field."""

from dataclasses import dataclass


@dataclass
class Ex(Exception):
    code: int


class Below(Ex):
    pass


@dataclass
class More(Ex):
    text: str = "m"

    def __repr__(self) -> str:
        return f"<{self.code} {self.text}>"


print(Ex(1) == Ex(1), Ex(1) == Ex(2), Ex(1) != Ex(1), str(Ex(4)))
print(
    Below(1) == Below(1), Below(1) == Ex(1), More(1) == More(1), More(1, "a") != More(1)
)
print(repr(More(3)))
try:
    raise Below(7)
except Ex as e:
    print(e.code, str(e), e == Below(7), e == Below(8))
