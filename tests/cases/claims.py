"""The claims @noalloc and @noraise (SPEC.md 4.5), and typing's @final and @override.
@noalloc code allocates nothing on the paths that do not raise: an operation that
raises is allowed, and the last call indexes past the end of a list (IndexError). An int
operation is allowed where its range is inside the small range (docs/design/integers.md 2.7):
a plain int's sum may be a big int, which allocates.
@noraise code lets no exception out but RecursionError: what may raise is caught."""
from dataclasses import dataclass
from typing import final, override

from snakehead.pragma import noalloc, noraise


@dataclass(frozen=True)
class Vec:
    x: float
    y: float

    def __add__(self, other: "Vec") -> "Vec":
        return Vec(self.x + other.x, self.y + other.y)

    def scaled(self, k: float) -> "Vec":
        return Vec(self.x * k, self.y * k)


class Body:
    def __init__(self, pos: Vec, vel: Vec) -> None:
        self.pos = pos
        self.vel = vel
        self.steps = 0

    @noalloc
    @noraise
    def step(self, dt: float) -> None:
        self.pos = self.pos + self.vel.scaled(dt)
        n = self.steps
        if 0 <= n < 1000000:
            self.steps = n + 1

    @final
    def speed(self) -> float:
        return abs(self.vel.x) + abs(self.vel.y)

    def label(self) -> str:
        return "body"


@final
class Rock(Body):
    @override
    def label(self) -> str:
        return "rock"


@noraise
@noalloc
def clamp(v: float, lo: float, hi: float) -> float:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


@noalloc
def peak(xs: list[int], n: int) -> int:
    s = 0
    for i in range(n):
        s = max(s, xs[i])
    return s


@noraise
def fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)


@noalloc
def count_in(d: dict[str, int], keys: list[str]) -> int:
    found = 0
    for k in keys:
        if k in d and d[k] > 0:
            found += 1
    return found


# a key just tested is not proven present: d[k] may raise KeyError, so the claim needs the try
@noraise
def count_safe(d: dict[str, int], keys: list[str]) -> int:
    found = 0
    for k in keys:
        try:
            found += d[k]
        except KeyError:
            pass
    return found


@noraise
def at(xs: list[int], i: int) -> int:
    try:
        return peak(xs, i)
    except IndexError:
        return -1


def main() -> None:
    b = Body(Vec(0.0, 0.0), Vec(1.5, -0.5))
    for _ in range(4):
        b.step(0.25)
    print(b.pos.x, b.pos.y, b.steps)
    print(clamp(3.5, 0.0, 1.0), clamp(-2.0, 0.0, 1.0), clamp(0.25, 0.0, 1.0))
    print(fib(20))
    print(count_in({"a": 1, "b": 2}, ["a", "c", "b", "b"]))
    print(count_safe({"a": 1, "b": 2}, ["a", "c", "b", "b"]))
    print(at([1, 2], 3), at([1, 2], 2))
    r = Rock(Vec(1.0, 1.0), Vec(-2.0, 0.5))
    print(r.label(), r.speed(), b.label())
    xs = [1, 2, 3]
    print(peak(xs, 3))
    print(peak(xs, 4))


if __name__ == "__main__":
    main()
