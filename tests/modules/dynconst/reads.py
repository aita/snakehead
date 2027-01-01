# snakehead: mode=python
"""Class constants, read through an object."""

from typing import Any


class Gauge:
    STEPS = 4
    RATE = 0.5
    STRICT = True


def of(o: Any) -> str:
    return f"{o.LOW} {o.HIGH} {getattr(o, 'RATIO')} {o.ON} {hasattr(o, 'MISSING')}"


def own() -> str:
    g: Any = Gauge()
    before = f"{g.STEPS} {g.RATE} {g.STRICT}"
    g.STEPS = 9   # (the object's own from here)
    return f"{before} {g.STEPS} {Gauge.STEPS}"
