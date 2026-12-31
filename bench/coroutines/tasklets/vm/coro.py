"""`coro` on the patched register VM (../../vm/frames.patch), which knows co_body and co_suspend by their names."""
from collections.abc import Callable, Generator

never: list[int] = []   # (co_body has to be a generator)


class Coro:
    def __init__(self, f: Generator[int, int, None]) -> None:
        self.f = f


def co_suspend(v: int) -> int:
    try:   # (more than one instruction, and not put into its callers: the patched VM writes over the first two)
        v += 1 if v < 0 else 0
    except KeyError:
        return -1
    return v


def co_body(body: Callable[[], None]) -> Generator[int, int, None]:
    body()
    if len(never) > 0:
        yield 0


def start(body: Callable[[], None]) -> Coro:
    return Coro(co_body(body))


def resume(c: Coro) -> bool:
    try:
        next(c.f)
    except StopIteration:
        return True
    return False


def suspend() -> None:
    co_suspend(0)
