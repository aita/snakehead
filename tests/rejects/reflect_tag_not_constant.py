# error: 15:23: an Annotated extra must be a constant: Hint is not a frozen dataclass of value fields
"""N5: Annotated extras are constants (literals, Enum members, value structs of
constants); an ordinary object would be made again by each get_type_hints() under deferred
annotations."""
from dataclasses import dataclass
from typing import Annotated


class Hint:
    pass


@dataclass
class P:
    x: Annotated[int, Hint()] = 0
