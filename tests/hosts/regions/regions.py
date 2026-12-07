"""Generators suspended inside regions while the collector runs (SPEC.md 7.4, 5).

The driver (regions_run.cpp; run.py under CPython) keeps the generators in Handles and resumes
each one step at a time, with collector steps in its test mode (one object marked per step,
each mark checked against a stop-the-world one) and whole collections between the rounds, while
churn() makes garbage. Some objects are held only by a region's fields: the manager of a `with`
block (`with_k`), an exception held while a finally with a yield runs (`held_k`), and a closing
inner generator a loop is iterating (with its own locals). They must survive every collection.
Two more are dropped while suspended (dropped(), nest()): the collector keeps them, with what
they hold, and they are closed after the collection, the second while the lazy sweep is under
way; the payloads their finally clauses save must stay intact.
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


class Saved:
    """What the driver holds (a Handle): the payloads dropped generators save as they close."""

    def __init__(self) -> None:
        self.payloads: list[Payload] = []


def new_saved() -> Saved:
    return Saved()


def dropped(seed: int, sink: Saved) -> Iterator[int]:
    """Dropped by the driver while suspended inside a with block inside a try/finally (SPEC.md
    5.2 A8): the collector hands it over instead of freeing it, and it is closed after the
    collection. Its finally saves its payload, which only it held, in the driver's Saved."""
    p = Payload(seed)
    try:
        with Scope(p):
            for k in range(100):
                yield seed + k
    finally:
        sink.payloads.append(p)
        print("dropped finally", p.name, len(sink.payloads))


def nest(seed: int, sink: Saved) -> Iterator[int]:
    """Dropped while delegating to dropped(): closing it closes the inner one first."""
    try:
        yield from dropped(seed, sink)
    finally:
        print("nest finally", seed)


def faulty(seed: int, sink: Saved) -> Iterator[int]:
    """Dropped while suspended; its finally fails on an index past the end (an operation's error,
    which the runtime raises by a jump): reported as ignored, as CPython does, and the run goes on."""
    try:
        for k in range(100):
            yield seed + k
    finally:
        print("faulty finally", len(sink.payloads))
        print(sink.payloads[99].name)
        print("never")


def saved_total(sink: Saved) -> int:
    total = 0
    for p in sink.payloads:
        total += p.total()
    return total


def garbage(seed: int) -> Payload:
    """Heap garbage for the driver (churn's stays in its frame)."""
    return Payload(seed)


def churn(r: int) -> int:
    """Garbage for the collector."""
    junk: list[str] = []
    for k in range(200):
        junk.append(f"j{r}-{k}")
    total = 0
    for s in junk:
        total += len(s)
    return total
