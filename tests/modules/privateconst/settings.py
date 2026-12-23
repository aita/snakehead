from typing import Final

_SIZE: Final = 10
_WIDE: Final = _SIZE * 3 + 1
_RATE: Final = 0.5
_ON: Final = True
_NAME: Final = "n"
_HUGE: Final = 2**70


def area(n: int, size: int = _SIZE, wide: int = -_WIDE) -> int:
    return n * size + wide


def label(rate: float = _RATE * 2, on: bool = not _ON, name: str = _NAME) -> str:
    return f"{rate} {on} {name}"


class Box:
    def __init__(self, n: int = _WIDE) -> None:
        self.n = n


def big(n: int = _HUGE) -> int:
    return n + 1
