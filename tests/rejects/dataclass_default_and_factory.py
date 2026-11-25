# error: 7:14: cannot specify both default and default_factory
from dataclasses import dataclass, field


@dataclass
class P:
    n: int = field(default=0, default_factory=lambda: 1)
