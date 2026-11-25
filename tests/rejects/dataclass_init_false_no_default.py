# error: 7:5: field n is not in __init__ (init=False) and has no default
from dataclasses import dataclass, field


@dataclass
class P:
    n: int = field(init=False)
