"""Type aliases beside module variables (over): `Vec = tuple[float, float]` and
`Score: TypeAlias = int` stay aliases, never module variables, while `scale`, rebound at the
module's top, and `history`, a list a function changes, are module variables (`global` in a
function is not supported yet: tests/rejects/global_in_function.py)."""
from typing import TypeAlias

Vec = tuple[float, float]
Score: TypeAlias = int
scale = 2.0
scale = scale * 1.5
history: list[Vec] = []


def grow(v: Vec) -> Vec:
    g = (v[0] * scale, v[1] * scale)
    history.append(g)
    return g


def count(xs: list[Vec]) -> Score:
    return len(xs)


def main() -> None:
    print(grow((1.0, 2.0)), grow((0.5, 0.5)))
    print(count(history), history)


if __name__ == "__main__":
    main()
