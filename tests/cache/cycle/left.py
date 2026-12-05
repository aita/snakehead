"""Imports right, which imports this module back."""
import right


def greet(name: str) -> str:
    return right.decorate("hello, " + name)


def shout(s: str) -> str:
    return s.upper()
