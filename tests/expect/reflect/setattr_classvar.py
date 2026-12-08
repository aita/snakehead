# expect: AttributeError: 'Gauge' object attribute 'LIMIT' is read-only
# expect-line: 17
"""SPEC.md 4.3 row 20: setattr() of a ClassVar's name shadows it per instance on CPython;
compiled code raises CPython's AttributeError for a slots=True class."""
from typing import ClassVar


class Gauge:
    LIMIT: ClassVar[int] = 10

    def __init__(self) -> None:
        self.level = 0


def main() -> None:
    g = Gauge()
    setattr(g, "LIM" + "IT", 3)
    print(g.LIMIT)


if __name__ == "__main__":
    main()
