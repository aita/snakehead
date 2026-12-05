"""Imports left back (a cycle): decorate() calls left.shout when it runs."""
import left


def decorate(s: str) -> str:
    return "<" + left.shout(s) + ">"
