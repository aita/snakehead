# error: 8:5: Cannot assign to final name "NAMES"
from typing import Final

NAMES: Final[list[str]] = []

def reset() -> None:
    global NAMES
    NAMES = []
