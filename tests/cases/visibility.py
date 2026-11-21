"""Export by name: public names are exported from the C++ module; names starting
with _ go into a namespace that is not exported (dunder names stay public)."""
from typing import Final

SCALE: Final = 3
_OFFSET: Final = 7


class _Helper:
    def __init__(self, base: int) -> None:
        self.base = base

    def apply(self, x: int) -> int:
        return self.base + x * SCALE


def _shifted(x: int) -> int:
    return x + _OFFSET


def compute(x: int) -> int:
    return _Helper(_shifted(x)).apply(x)


def main() -> None:
    print(compute(2), compute(-1))


if __name__ == "__main__":
    main()
