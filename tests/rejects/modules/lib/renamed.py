"""A module assigning its own __name__ (tests/rejects/modules/assign_name_imported.py)."""
__name__ = "renamed"


def who() -> str:
    return __name__
