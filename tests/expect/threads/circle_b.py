# expect-helper
"""The other half of circle_a."""

name = "b"


def other() -> str:
    import circle_a

    return circle_a.name


seen = other()
