"""A host API written by hand (no handmade_setter.cppm exists): a setter of another type."""
from typing import Final

from snakehead.pragma import cpp

__cpp_module__: Final = "handmade_setter"


@cpp("handmade_setter::Dial")
class Dial:
    @property
    def turn(self) -> float: ...

    @turn.setter
    @cpp("handmade_setter::Dial::set_turn")
    def turn(self, value: int) -> None: ...
