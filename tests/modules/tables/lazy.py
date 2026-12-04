"""Imported only inside a function of tables.py: initialised at the first call reaching it."""
import registry


def made() -> list[int]:
    registry.log("lazy")
    return []


calls = made()
