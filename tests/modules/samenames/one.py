from dataclasses import dataclass

from box import Some


@dataclass(frozen=True, slots=True)
class Kind:
    n: int


def f(a: Some[Kind], b: Some[Kind]) -> bool:
    return a == b
