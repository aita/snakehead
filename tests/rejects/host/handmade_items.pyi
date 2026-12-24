"""A host API written by hand (no handmade_items.cppm exists): a __getitem__ without a __len__."""
from typing import Final

from snakehead.pragma import cpp

__cpp_module__: Final = "handmade_items"


@cpp("handmade_items::Shelf")
class Shelf:
    @cpp("handmade_items::Shelf::at")
    def __getitem__(self, index: int) -> int: ...
