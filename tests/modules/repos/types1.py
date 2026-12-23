from dataclasses import dataclass
from enum import Enum


class Kind(Enum):
    A = "a"
    B = "b"


@dataclass(frozen=True)
class Key:
    k: Kind
    n: int


@dataclass
class Row:
    key: Key
    w: float = 0.5
