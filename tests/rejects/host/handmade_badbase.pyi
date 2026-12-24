"""A host API written by hand (no handmade_badbase.cppm exists): a base class that does not exist."""
from typing import Final

from snakehead.pragma import cpp

__cpp_module__: Final = "handmade_badbase"


@cpp("handmade_badbase::Odd")
class Odd(Nowhere):
    ...
