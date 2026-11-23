"""Generators suspended inside regions while the collector runs (SPEC.md 7.4, 5).

The driver (regions_run.cpp; run.py under CPython) keeps the generators in Handles and resumes
each one step at a time, with collector steps in its test mode (one object marked per step,
each mark checked against a stop-the-world one) and whole collections between the rounds, while
churn() makes garbage. Some objects are held only by a region's fields: the manager of a `with`
block (`with_k`), an exception held while a finally with a yield runs (`held_k`), and a closing
inner generator a loop is iterating (with its own locals). They must survive every collection.
"""
from collections.abc import Iterator
from types import TracebackType


class Payload:
    def __init__(self, seed: int) -> None:
        self.values = [seed * k + 1 for k in range(6)]
        self.name = f"payload{seed}"

    def total(self) -> int:
        return sum(self.values)


class Boom(Exception):
    def __init__(self, payload: Payload) -> None:
        super().__init__()
        self.payload = payload


class Scope:
    def __init__(self, payload: Payload) -> None:
        self.payload = payload

    def __enter__(self) -> None:
        print("enter", self.payload.name)

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> bool:
        print("exit", self.payload.name, self.payload.total())
        return self.payload.total() < 0   # never swallows


def held(seed: int) -> Iterator[int]:
    """Suspended in a finally while a Boom is pending: the Boom, and its payload, are held only
    by the generator's held field."""
    try:
        try:
            raise Boom(Payload(seed))
        finally:
            yield 1
            yield 2
    except Boom as e:
        print("caught", e.payload.name, e.payload.total())
    yield 3


def scoped(seed: int) -> Iterator[int]:
    """Suspended inside a with block whose manager is held only by the with field."""
    with Scope(Payload(seed)):
        for k in range(3):
            yield seed + k
    yield -1


def inner(seed: int) -> Iterator[int]:
    p = Payload(seed)
    try:
        for v in p.values:
            yield v
    finally:
        print("inner finally", p.name, p.total())


def outer(seed: int) -> Iterator[int]:
    """Iterating a closing generator: the inner generator (and the Payload in its locals) is
    held only by the outer one's loop field."""
    try:
        for v in inner(seed):
            if v > 3 * seed + 1:
                break
            yield v * 10
    finally:
        print("outer finally")
    yield 0


def churn(r: int) -> int:
    """Garbage for the collector."""
    junk: list[str] = []
    for k in range(200):
        junk.append(f"j{r}-{k}")
    total = 0
    for s in junk:
        total += len(s)
    return total
