# expect: OverflowError: 1e+300 does not fit in f32
# expect-line: 18
"""SPEC.md 4.3 row 21: setattr() of a finite float beyond float32's range into an f32 field:
the OverflowError f32(x) raises (3.3). CPython stores the float."""
from typing import Any

from snakehead.types import f32


class Mixer:
    def __init__(self) -> None:
        self.gain = f32(0.5)


def main() -> None:
    m = Mixer()
    v: Any = 1e300
    setattr(m, "ga" + "in", v)
    print(m.gain)


if __name__ == "__main__":
    main()
