"""The package's initialisation: imports helpers, which imports this package back."""
from helpers import shout

VERSION = "1.0"


def title() -> str:
    return shout("game") + " " + VERSION
