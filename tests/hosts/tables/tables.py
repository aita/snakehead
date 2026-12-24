"""The tables test's host API under CPython: what tables.pyi describes (tables.cppm is the
compiled host)."""
from snakehead.types import i32


def tally(words: list[str]) -> dict[str, int]:
    out: dict[str, int] = {}
    for w in words:
        out[w] = out.get(w, 0) + 1
    return out


def total(counts: dict[str, int]) -> int:
    return sum(counts.values())


def bump(counts: dict[str, int], key: str, by: int) -> None:
    counts[key] = counts.get(key, 0) + by


def lookup(counts: dict[str, int], key: str) -> int:
    if key not in counts:
        raise KeyError(key)
    return counts[key]


def drop(counts: dict[str, int], key: str) -> bool:
    if key in counts:
        del counts[key]
        return True
    return False


def longest(runs: dict[str, list[int]]) -> int:
    best = 0
    for run in runs.values():
        best = max(best, len(run))
    return best


def place(grid: dict[tuple[int, int], str], x: int, y: int, what: str) -> None:
    grid[(x, y)] = what


def row_count(grid: dict[tuple[int, int], str], y: int) -> int:
    return sum(1 for at in grid if at[1] == y)


def weigh(table: dict[float, float], at: float) -> float:
    if at != at:
        raise ValueError("cannot use a nan as a dict key or a set element")
    return table.get(at, 0.0)


def mean(samples: dict[i32, float]) -> float:
    total_ = 0.0
    n = 0
    for k, v in samples.items():
        total_ += v * float(k)
        n += k
    return 0.0 if n == 0 else total_ / float(n)


def multiples(step: int, below: int) -> set[int]:
    return set(range(0, below, step))


def set_sum(s: set[int]) -> int:
    return sum(s)


def tag(tags: set[str], t: str) -> None:
    tags.add(t)


def untag(tags: set[str], t: str) -> bool:
    if t in tags:
        tags.discard(t)
        return True
    return False


_kept: dict[str, int] | None = None


def watch(counts: dict[str, int]) -> None:
    global _kept
    _kept = counts


def watched_total() -> int:
    return total(_kept) if _kept is not None else 0


def watched() -> dict[str, int]:
    return _kept if _kept is not None else {}


class Shelf:
    """A shelf of a few slots: plain methods, and three virtual ones a script class overrides."""

    def __init__(self) -> None:
        self.capacity = 4
        self.used = 0
        self.label_id = 0

    def room(self) -> int:
        return self.capacity - self.used

    def put(self, n: int) -> None:
        if n > self.room():
            raise ValueError("the shelf is full")
        self.used += n

    def label(self) -> str:
        names = ["pantry", "garage", "atelier"]
        return names[self.label_id] if 0 <= self.label_id < 3 else "other"

    def relabel(self, id: int) -> None:
        self.label_id = id

    def mentions(self, text: str) -> int:
        return text.count(self.label())

    def contents(self) -> dict[str, int]:
        return {self.label(): self.used, "free": self.room()}

    def take(self, wanted: dict[str, int]) -> None:
        for name, n in wanted.items():
            fits = min(n, self.room())
            self.used += fits
            wanted[name] = n - fits

    def sneaky_count(self) -> int:
        return len(self.contents())

    def audit(self) -> int:
        if self.used == 0:
            raise ValueError("an empty shelf")
        return self.used

    def score(self) -> float:
        return self.used / self.capacity

    def grow(self, by: int) -> None:
        self.capacity += by
