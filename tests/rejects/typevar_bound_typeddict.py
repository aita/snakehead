# error: 4:24: TypedDict is no type of its own
from typing import TypedDict, TypeVar

T = TypeVar("T", bound=TypedDict)
