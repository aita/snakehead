"""An int where a float is expected (mypy's numeric promotion): converted to a float.
Each value printed here is a float on both sides, so CPython and the compiled program agree."""
from dataclasses import dataclass

@dataclass
class Body:
    mass: float = 1
    drag: float | None = None


class Mover:
    def __init__(self, x: float, y: float = 0) -> None:
        self.x = x
        self.y = y
        self.vx: float = 0

    def step(self, dt: float) -> None:
        self.x += self.vx * dt
        self.vx = 2


def scale(v: float, k: float = 2) -> float:
    return v * k


def half(n: int) -> float:
    if n == 0:
        return 0
    return n / 2


def maybe(n: int) -> float | None:
    if n < 0:
        return None
    return n


def main() -> None:
    x: float = 2
    x += 0.5
    print(x, scale(3) * 1.0, scale(1.5, 4), half(0) + 0.0, half(5))
    m = Mover(1)
    m.step(1.0)
    m.step(0.5)
    print(m.x + 0.0, m.y * 1.0, m.vx * 1.0)
    xs: list[float] = [1, 2.5, 3]
    xs.append(4)
    xs[0] = 7
    print(sum(xs, 0.0), [v * 1.0 for v in xs])
    d: dict[str, float] = {"a": 1}
    d["b"] = 2
    print(d["a"] + d["b"] + 0.0)
    b = Body(5)
    print(b.mass * 1.0, Body().mass + 0.0, Body(2, 3).drag is not None)
    print(maybe(-1), maybe(4) is None)
    t: tuple[float, float] = (1, 2)
    print(t[0] + t[1] + 0.0)
    n = 7
    y: float = n
    print(y * 1.0)


if __name__ == "__main__":
    main()
