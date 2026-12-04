"""Imports its sibling b while names.kin is still loading, in both forms."""
import names.kin.b
from . import b


def siblings() -> str:
    return __name__ + " > " + b.tag() + " | " + names.kin.b.__name__
