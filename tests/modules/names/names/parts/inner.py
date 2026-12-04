"""A module two levels down: __name__ is "names.parts.inner"."""


def who() -> str:
    return "I am " + __name__
