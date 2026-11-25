"""Literal types (typing.Literal) of ints, strs, bools and Enum members: held as their
type, narrowed by ==, `is`, `in` and `not in` a tuple of constants, exhausted for
assert_never, as fields, parameters, returns, list elements and dict keys."""
from dataclasses import dataclass
from enum import Enum
from typing import Final, Literal, assert_never

Mode = Literal["fast", "slow"]


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3


LIMIT: Final = 3


def speed(m: Literal["fast", "slow"]) -> int:
    if m == "fast":
        return 10
    elif m == "slow":
        return 1
    else:
        assert_never(m)


def pick(n: int) -> Literal["fast", "slow"]:
    if n > 2:
        return "fast"
    return "slow"


def shade(c: Color) -> str:
    if c == Color.RED:
        return "warm"
    elif c is Color.GREEN:
        return "fresh"
    elif c == Color.BLUE:
        return "cool"
    else:
        assert_never(c)


def dice(d: Literal[1, 2, 3, 4, 5, 6]) -> str:
    if d in (1, 2, 3):
        return "low " + str(d)
    return "high " + str(d + 0)


def warm(c: Literal[Color.RED, Color.GREEN]) -> bool:
    return c == Color.RED


def flag(on: Literal[True]) -> str:
    return "on" if on else "off"


def first_word(w: Literal["a", "b", "c"]) -> Literal["a", "b"]:
    if w not in ("a", "b"):
        return "a"
    else:
        return w


@dataclass
class Job:
    name: str
    mode: Literal["fast", "slow"] = "slow"


def main() -> None:
    m: Mode = "fast"
    print(m, speed(m), speed("slow"))
    x = pick(5)
    print(x, speed(x))
    x = pick(1)
    print(x, len(x), x.upper())
    for c in Color:
        print(shade(c))
    for d in [1, 4]:
        print(dice(1) if d == 1 else dice(6))
    print(warm(Color.RED), warm(Color.GREEN), flag(True))
    print(first_word("b"), first_word("c"))
    j = Job("build")
    print(j)
    j.mode = "fast"
    print(j.mode, speed(j.mode))
    modes: list[Literal["fast", "slow"]] = ["fast", "slow"]
    modes.append("fast")
    print(modes, [speed(k) for k in modes])
    counts: dict[Mode, int] = {"fast": 0}
    counts["slow"] = LIMIT
    print(counts)
    level: Literal[1, 2, 3] = 2
    print(level * 10, level == 2)
    choice = "slow" if level > 1 else "fast"
    print(choice)


if __name__ == "__main__":
    main()
