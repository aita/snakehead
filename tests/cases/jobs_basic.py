"""Jobs (the engine's docs/design/jobs-0.2.md): functions submitted with jobs.submit run on another
thread, each on a heap of its own; their arguments are sendable values (copied into that heap) and
result() hands what the job built to the caller. An exception that leaves a job is raised again by
result(), each time it is called."""
from dataclasses import dataclass
from typing import Final

from snakehead import jobs

LIMIT: Final = 200


@dataclass
class Tally:
    name: str
    total: int
    parts: list[int]


class Overflow(Exception):
    def __init__(self, limit: int) -> None:
        super().__init__()
        self.limit = limit


def squares(n: int) -> list[int]:
    return [i * i for i in range(n)]


def tally(name: str, n: int, step: int) -> Tally:
    parts = [i * step for i in range(n)]
    return Tally(name.upper(), sum(parts), parts)


def collatz(start: int, limit: int) -> int:
    steps = 0
    n = start
    while n != 1:
        n = n // 2 if n % 2 == 0 else 3 * n + 1
        steps += 1
        if steps > limit:
            raise Overflow(limit)
    return steps


def label(pair: tuple[str, int], scale: float) -> str:
    return f"{pair[0]}={pair[1] * scale:.1f}"


def weigh(xs: tuple[float, ...], words: tuple[tuple[str, int], ...]) -> str:
    total = sum(xs, 0.0) + sum(n for _, n in words)
    return f"{len(xs)} {len(words)} {total:.1f} {words[-1][0]} {LIMIT}"


def nothing(n: int) -> None:
    xs = [str(i) for i in range(n)]
    xs.clear()


def main() -> None:
    a = jobs.submit(squares, 10)
    b = jobs.submit(tally, "sum", 5, 3)
    cs = [jobs.submit(collatz, s, LIMIT) for s in [6, 7, 27, 97]]
    d = jobs.submit(label, ("x", 4), 2.5)
    e = jobs.submit(nothing, 100)
    print(a.result())
    t = b.result()
    print(t.name, t.total, t.parts)
    t.parts.append(99)
    print(len(t.parts), b.result().parts[-1])
    for c in cs:
        try:
            print("steps", c.result())
        except Overflow as err:
            print("overflow", err.limit)
    print(d.result())
    xs: tuple[float, ...] = (1.5, 2.5)
    words: tuple[tuple[str, int], ...] = (("x", 1), ("y", 2), ("z", 3))
    w = jobs.submit(weigh, xs, words)
    print(w.result())
    e.result()
    print("nothing", e.done())
    print(a.done(), b.done())
    f = jobs.submit(collatz, 27, 10)
    for _ in range(2):
        try:
            f.result()
        except Overflow as err:
            print("again", err.limit)


if __name__ == "__main__":
    main()
