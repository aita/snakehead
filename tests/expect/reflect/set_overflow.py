# expect: OverflowError: the value does not fit in field 'armour' of 'Drone'
# expect-line: 18
# expect-cpython: OverflowError
"""R4: reflect.set() range-checks a fixed-width int field, on both sides (snakehead.i32 raises
OverflowError under CPython, as compiled code faults)."""
from dataclasses import dataclass

from snakehead import i32, reflect


@dataclass
class Drone:
    armour: i32 = i32(5)


def main() -> None:
    d = Drone()
    reflect.set(d, "armour", 1 << 40)
    print(d.armour)


if __name__ == "__main__":
    main()
