# expect: TypeError: 'LIMIT' is a ClassVar of 'Gauge': setattr() would shadow it per instance
# expect-line: 17
"""section 6: setattr() of a ClassVar's name shadows it per instance on CPython; compiled
code faults."""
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
