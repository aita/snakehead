"""A host API written by hand (no handmade_field.cppm exists): a field stubgen would leave out."""
from typing import Final

from snakehead.pragma import cpp

__cpp_module__: Final = "handmade_field"


@cpp("handmade_field::Part")
class Part:
    weight: float


@cpp("handmade_field::Holder")
class Holder:
    part: Part
