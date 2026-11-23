"""Imports beyond `import m` and `from m import x` (SPEC.md 7.2): `from m import *` with and
without __all__, imports inside functions, locals named like imported modules, `import ... as`
of a built-in module, and a module found on snakehead.build's paths (../shared, which CPython finds
on PYTHONPATH). The last line raises KeyError in tools.py, uncaught."""
import math as m

import measures
import tools
from colors import *
from tools import *


def count_items(tools: list[int]) -> int:
    """A parameter named like an imported module: tools is the list here."""
    total = 0
    for t in tools:
        total += t
    return total + len(tools)


def shadowed() -> int:
    """A local named like an imported module."""
    measures = [1, 2, 3]
    measures.append(4)
    return len(measures)


def lazy_area(w: float, h: float) -> float:
    from measures import area

    return area(w, h)


def lazy_root(x: float) -> float:
    import math

    return math.sqrt(x) + m.sqrt(x + 9.0)


def lazy_module(n: int) -> int:
    import tools as t

    return t.double(n) + tools.triple(n)


def nested(n: int) -> int:
    import colors

    def inner(k: int) -> int:
        return colors.mix(k, n)

    return inner(1)


def main() -> None:
    print(RED, GREEN, mix(RED, GREEN), Shade.DARK, Shade.LIGHT.value)
    print(double(4), triple(2), Counter(3).bump(), tools.double(5))
    print(count_items([1, 2, 3]), shadowed(), lazy_area(2.0, 3.5), lazy_root(16.0), lazy_module(21), nested(4))
    print([tools * 2 for tools in range(3)], [measures for measures in "ab"])
    print(measures.UNIT, measures.area(1.0, 2.0), measures.Box(2.0).volume())
    tools.lookup("missing")


if __name__ == "__main__":
    main()
