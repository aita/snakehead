"""A module whose function rebinds its variable (tests/rejects/modules/import_rebound_in_function.py)."""
X = 0


def bump() -> None:
    global X
    X += 1
