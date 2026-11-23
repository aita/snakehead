"""Calls the base class's methods: redone when animals.py's interface changes."""
from animals import Animal


def chorus(xs: list[Animal]) -> str:
    return ", ".join([x.speak() for x in xs])
