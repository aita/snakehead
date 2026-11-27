# error: 13:23: fields() of Plain, which is not a dataclass: CPython raises TypeError
"""dataclasses.fields() of a class that is no dataclass, with none above or below it: CPython's
TypeError always."""
from dataclasses import fields


class Plain:
    def __init__(self) -> None:
        self.n = 1


def count(p: Plain) -> int:
    return len(fields(p))
