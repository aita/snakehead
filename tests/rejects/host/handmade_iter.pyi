"""A host API written by hand (no handmade_iter.cppm exists): an __iter__ of the host's own."""
from typing import Final

from snakehead.pragma import cpp

__cpp_module__: Final = "handmade_iter"


@cpp("handmade_iter::Shelf")
class Shelf:
    @cpp("handmade_iter::Shelf::len")
    def __len__(self) -> int: ...

    @cpp("handmade_iter::Shelf::iter")
    def __iter__(self) -> int: ...
