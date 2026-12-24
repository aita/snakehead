"""A host API written by hand (no handmade_below.cppm exists): a container below a class that is none."""
from typing import Final

from snakehead.pragma import cpp

__cpp_module__: Final = "handmade_below"


@cpp("handmade_below::Node")
class Node:
    def name(self) -> str: ...


@cpp("handmade_below::Group")
class Group(Node):
    @cpp("handmade_below::Group::len")
    def __len__(self) -> int: ...
