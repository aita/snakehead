"""Imports game where it needs it: inside the function, at its first call."""


def clamp(n: int) -> int:
    import game

    return min(n, game.LIMIT)
