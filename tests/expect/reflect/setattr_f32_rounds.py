# expect: TypeError: field 'gain' of 'Mixer' takes f32, not float: storing would round it
# expect-line: 18
"""SPEC.md 4.3 row 21: setattr() of a float an f32 field would round. CPython stores the float
as it is, so compiled code raises TypeError; reflect.set() rounds, on both sides."""
from typing import Any

from snakehead.types import f32


class Mixer:
    def __init__(self) -> None:
        self.gain = f32(0.5)


def main() -> None:
    m = Mixer()
    v: Any = 0.1
    setattr(m, "ga" + "in", v)
    print(m.gain)


if __name__ == "__main__":
    main()
