# error: 14:46: an Enum member as a metadata value is not supported yet
""": a metadata value is boxed as Any (Mapping[str, Any]), and an Enum member in an Any is
step 2's."""
from dataclasses import dataclass, field
from enum import Enum


class Mode(Enum):
    A = 1


@dataclass
class P:
    x: int = field(default=0, metadata={"m": Mode.A})
