"""Reads hub.Tool when make() is called, by which time hub has bound it."""
import hub


def make() -> hub.Tool:
    return hub.Tool("hammer")
