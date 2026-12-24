"""Dicts and sets across the boundary, both ways (SPEC.md 5.2 B13-B16), and a host class's
methods called through snakehead::host_call (B17-B19).

A dict or a set crosses as itself: the host gets a handle to the script's own table, and a
dict or set the host makes is an ordinary script object, so a change either side makes is the
other's too, during the call and after it. The host keeps one past the call in a Handle
(watch()); the driver (tables_run.cpp; run.py under CPython) runs the collector's steps, in its
test mode, between these functions. A host method reports a fault as a host function does, and
a str crosses it as a std::string_view both ways.
"""
from snakehead.types import i32, i64
from tables import (Shelf, bump, drop, longest, lookup, mean, multiples, place, row_count, set_sum, tag, tally,
                    total, untag, watch, watched, watched_total, weigh)


class Crate(Shelf):
    """A script class overriding the host's virtual methods: a call through Shelf lands here."""

    def __init__(self, extra: int) -> None:
        super().__init__()
        self.extra = extra

    def audit(self) -> int:
        return self.room() + self.extra

    def score(self) -> float:
        # super() of a host's virtual method: the host's own, not this override again
        return super().score() + float(self.extra) / 2

    def grow(self, by: i64) -> None:
        # the host's std::int64_t is i64 (its stub's), in the override's signature too
        super().grow(by)
        self.extra += int(by) * 2


def dicts() -> None:
    counts = tally(["fir", "oak", "fir", "elm", "oak", "fir"])
    print("tally", counts, total(counts))
    # the script changes the host's dict; the host sees it
    counts["ash"] = 4
    print("total", total(counts))
    # the host changes the script's dict in place
    bump(counts, "oak", 10)
    bump(counts, "yew", 1)
    print("bumped", counts, len(counts))
    print("lookup", lookup(counts, "yew"), drop(counts, "fir"), drop(counts, "fir"), counts)
    runs: dict[str, list[int]] = {"a": [1, 2, 3], "b": [4], "c": []}
    print("longest", longest(runs))
    for k in range(4):
        runs["c"].append(k)
    print("longest", longest(runs))
    grid: dict[tuple[int, int], str] = {(0, 0): "rock"}
    for x in range(3):
        place(grid, x, 1, f"tree{x}")
    place(grid, 0, 0, "moss")
    print("grid", grid, row_count(grid, 1), row_count(grid, 0), row_count(grid, 5))
    table = {0.5: 2.0, 1.5: 3.0, -0.0: 7.0}
    print("weigh", weigh(table, 0.5), weigh(table, 2.5), weigh(table, 0.0))
    samples: dict[i32, float] = {i32(1): 2.0, i32(3): 4.0}
    print("mean", mean(samples))


def sets() -> None:
    evens = multiples(2, 11)
    print("evens", sorted(evens), set_sum(evens))
    evens.add(100)
    evens.discard(0)
    print("sum", set_sum(evens), len(evens), 100 in evens)
    tags = {"red"}
    tag(tags, "blue")
    tag(tags, "red")
    tag(tags, "grün")
    print("tags", sorted(tags), untag(tags, "red"), untag(tags, "red"), sorted(tags))


def keep() -> None:
    """A dict only the host keeps once this returns; its keys are fresh strs."""
    d: dict[str, int] = {}
    for k in range(50):
        d[f"k{k}"] = k
    watch(d)
    d["late"] = 1000
    print("watched", watched_total())


def churn() -> None:
    """Garbage between keep() and check_kept(), while the collector marks."""
    junk: list[dict[str, int]] = []
    for k in range(200):
        junk.append({f"g{k}": k, f"h{k}": -k})
    print("junk", len(junk))


def check_kept() -> None:
    w = watched()
    print("kept", len(w), w["k49"], w["late"], watched_total())
    for k in range(50):
        w[f"k{k}"] = 1
    print("after", watched_total())


def shelves() -> None:
    s = Shelf()
    print("room", s.room(), s.label())
    s.put(3)
    print("room", s.room(), s.score(), s.audit())
    s.relabel(2)
    print("label", s.label(), s.mentions("an atelier, the atelier, ateliers"), s.mentions("é atelier é"), s.mentions(""))
    wanted = {"jars": 2, "tins": 5}
    # the host's method changes the script's dict in place
    s.take(wanted)
    print("wanted", wanted, s.room(), s.contents())
    c = Crate(7)
    c.put(1)
    print("crate", c.audit(), c.score(), c.room(), c.label())
    all_shelves: list[Shelf] = [s, c]
    for x in all_shelves:
        print("audit", x.audit(), x.score())
        x.grow(i64(3))
        print("grown", x.room(), x.audit())


def growing() -> int:
    """The host adds keys to the dict being iterated: the loop's next step faults, as CPython
    raises RuntimeError (SPEC.md 5.2 B16)."""
    d = {"a": 1, "b": 2}
    n = 0
    for k in d:
        bump(d, k + k, 1)
        n += 1
    return n


def overfull() -> None:
    """A host method reports a fault: raised at its call."""
    s = Shelf()
    s.put(3)
    s.put(2)
    print("not reached")


def empty_audit() -> None:
    """The host's own implementation of a virtual method reports a fault."""
    s = Shelf()
    print("audit", s.audit())


def missing() -> None:
    print("lookup", lookup({"a": 1}, "b"))


def nan_key() -> None:
    print("weigh", weigh({1.0: 2.0}, float("nan")))
