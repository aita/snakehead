"""A host API written by hand (no handmade_noraise.cppm exists): @noraise on a function."""
from typing import Final

from snakehead.pragma import cpp, noraise

__cpp_module__: Final = "handmade_noraise"


@cpp("handmade_noraise::ping")
@noraise
def ping() -> int: ...
