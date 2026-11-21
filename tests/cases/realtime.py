"""@realtime claims: code that does not allocate, raises no user exception and
calls no host function that can re-enter script code. Faulting is allowed: the
last call indexes past the end of a list (IndexError)."""
from dataclasses import dataclass

from snakehead import realtime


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

    @realtime
    def step(self, dt: float) -> None:
        self.pos = self.pos + self.vel.scaled(dt)
        self.steps += 1


@realtime
def clamp(v: float, lo: float, hi: float) -> float:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


@realtime
def total(xs: list[int], n: int) -> int:
    s = 0
    for i in range(n):
        s += xs[i]
    return s


@realtime
def fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)


@realtime
def count_in(d: dict[str, int], keys: list[str]) -> int:
    found = 0
    for k in keys:
        if k in d:
            found += d[k]
    return found


def main() -> None:
    b = Body(Vec(0.0, 0.0), Vec(1.5, -0.5))
    for _ in range(4):
        b.step(0.25)
    print(b.pos.x, b.pos.y, b.steps)
    print(clamp(3.5, 0.0, 1.0), clamp(-2.0, 0.0, 1.0), clamp(0.25, 0.0, 1.0))
    print(fib(20))
    print(count_in({"a": 1, "b": 2}, ["a", "c", "b", "b"]))
    xs = [1, 2, 3]
    print(total(xs, 3))
    print(total(xs, 4))


if __name__ == "__main__":
    main()
