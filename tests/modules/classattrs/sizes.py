"""A module with an __all__, whose class has attributes computed in its body."""

__all__ = ["Box"]


def _side() -> int:
    return 3


class Box:
    side = _side()
    area = side * side
    names = ["box"]
