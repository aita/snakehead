"""A subpackage: its modules read their own and each other's __name__."""
from . import inner


def labelled() -> str:
    return __name__ + " > " + inner.__name__
