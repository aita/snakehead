# error: 7:5: Unit is defined only later in the module's top (line 6): CPython raises NameError here (define it before this line)
from typing import ClassVar


# Only a standard module's class may give an attribute a value of its own class (datetime's timedelta.min).
class Unit:
    one: ClassVar["Unit"] = Unit(1)

    def __init__(self, n: int) -> None:
        self.n = n


print(Unit.one.n)
