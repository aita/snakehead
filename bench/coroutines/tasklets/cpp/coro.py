"""`coro` on the C++ path: a stack for each (../../cpp/co.hpp)."""
from collections.abc import Callable

from co import Fiber, done
from co import resume as co_resume, start as co_start, suspend as co_suspend


class Coro:
    def __init__(self, f: Fiber) -> None:
        self.f = f


def start(body: Callable[[], None]) -> Coro:
    def run(v: int) -> int:
        body()
        return 0

    f = co_start(run)
    return Coro(f)


def resume(c: Coro) -> bool:
    """To its next stop: whether it has ended."""
    r = co_resume(c.f, 0)
    return r == 0 and done(c.f)


def suspend() -> None:
    r = co_suspend(0)
    assert r == 0
