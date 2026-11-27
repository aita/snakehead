# expect: TypeError: 'scale' is an InitVar of 'Shape': CPython would give the class default
# expect-line: 21
"""section 6: getattr() of an InitVar's name gives the class default on CPython (the
InitVar is no attribute of the object); compiled code faults."""
from dataclasses import InitVar, dataclass


@dataclass
class Shape:
    size: float = 1.0
    scale: InitVar[float] = 2.0

    def __post_init__(self, scale: float) -> None:
        self.size *= scale


def main() -> None:
    s = Shape()
    print(s.size)
    name = "sca" + "le"
    v = getattr(s, name)
    print(v is None)


if __name__ == "__main__":
    main()
