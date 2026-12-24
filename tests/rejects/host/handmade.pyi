"""A host API written by hand (no handmade.cppm exists): a method stubgen would leave out."""
from typing import Final

from snakehead.pragma import cpp, reenters

__cpp_module__: Final = "handmade"


@cpp("handmade::Gadget")
class Gadget:
    @reenters
    def replay(self) -> bool: ...
