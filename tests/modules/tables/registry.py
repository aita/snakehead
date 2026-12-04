"""Imported first by tables.py, and by rules.py (a diamond: initialised once)."""


class Player:
    def __init__(self, name: str) -> None:
        self.name = name
        REGISTRY.append(self)


def log(what: str) -> int:
    EVENTS.append(what)
    return len(EVENTS)


EVENTS: list[str] = []
REGISTRY: list[Player] = []
LEVELS: tuple[int, ...] = (1, 2, 3)
items: list[int] = [1, 2]
HERO = Player("hero")
FIRST = log("registry")


def bump() -> None:
    items.append(len(items) + LEVELS[2])
