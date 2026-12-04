"""Module variables (COMPILER.md, "Module variables"): tables and objects computed when a
module is initialised, read by functions and methods of the module and of others (`m.x`,
`from m import x`), changed through their contents; each module initialised once, in CPython's
order (an imported module before the next statement of the module importing it, a diamond of
imports once, a module imported only inside a function at the first call reaching the import)."""
from dataclasses import dataclass
from typing import Final

import registry
from registry import HERO, LEVELS, Player, bump, log
from rules import RULES, rule_count


@dataclass(frozen=True)
class Vec:
    x: int
    y: int


ORIGIN = Vec(1, 2)
NAMES: list[str] = ["a", "b"]
SIZES: Final = (3, 4)
SCALE = 2.5
LOOKUP = {n: len(n) * 2 for n in NAMES}
_hidden = [10]
START = log("tables")


class Walker:
    def __init__(self) -> None:
        self.at = ORIGIN

    def where(self) -> str:
        return f"{self.at.x},{self.at.y} {NAMES[0]} {SCALE}"


def area() -> int:
    return SIZES[0] * SIZES[1] + _hidden[0]


def counted() -> int:
    import lazy
    lazy.calls.append(len(lazy.calls))
    return len(lazy.calls)


def main() -> None:
    print(registry.EVENTS)
    registry.items.append(3)
    bump()
    print(registry.items, len(registry.items), LEVELS)
    print(Walker().where(), HERO.name, Player("z").name, len(registry.REGISTRY))
    NAMES.append("c")
    print(NAMES, LOOKUP, area(), START)
    print(RULES, rule_count())
    print(counted(), counted())
    print(registry.EVENTS)


if __name__ == "__main__":
    main()
