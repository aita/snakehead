# error: 14:26: this default reads D, which the class body binds: CPython reads the class's D here
"""A method's default is evaluated in the class body (review): the class's own D (1) hides
the module's Final D (0), so CPython prints 10. Snakehead reads module names there only."""
from dataclasses import dataclass
from typing import Final

D: Final = 0


@dataclass
class C:
    D: int = 1

    def m(self, x: int = 10 // D) -> int:
        return x


print(C().m())
