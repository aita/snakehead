"""The experiment's stackful coroutines (co.hpp)."""
from collections.abc import Callable
from typing import Final

from snakehead.pragma import allocates, cpp, reenters

__cpp_header__: Final = "co.hpp"


@cpp("co::Fiber")
class Fiber: ...


@cpp("co::start")
@allocates
def start(body: Callable[[int], int]) -> Fiber: ...

@cpp("co::resume")
@reenters
def resume(f: Fiber, v: int) -> int: ...

@cpp("co::suspend")
@reenters
def suspend(v: int) -> int: ...

@cpp("co::done")
def done(f: Fiber) -> bool: ...

@cpp("co::stacks")
def stacks() -> int: ...

@cpp("co::rss_kb")
def rss_kb() -> int: ...
