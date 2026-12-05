"""Imports rules at the top; rules imports this module back inside a function."""
import rules

LIMIT: int = 3


def score(n: int) -> int:
    return rules.clamp(n) * 2
