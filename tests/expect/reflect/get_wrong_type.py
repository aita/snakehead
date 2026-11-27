# expect: TypeError: field 'label' of 'Drone' holds a str, not the type reflect.get() asked for
# expect-line: 17
# expect-cpython: TypeError
"""4.2: reflect.get() of a field whose type is not the one asked for: a TypeError on both
sides (P3)."""
from dataclasses import dataclass

from snakehead import reflect


@dataclass
class Drone:
    label: str = "a"


def main() -> None:
    print(reflect.get(Drone(), "label", int))


if __name__ == "__main__":
    main()
