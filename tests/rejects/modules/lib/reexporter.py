"""A module the rejects in tests/rejects/modules import: it imports double without re-exporting
it (mypy --strict: no implicit re-export; `from lib.helpers import double as double` would)."""
from lib.helpers import double


def quadruple(x: int) -> int:
    return double(double(x))
