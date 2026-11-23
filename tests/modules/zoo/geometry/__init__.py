"""The geometry package: re-exports Vec from its submodule."""
from geometry.vec import Vec, dot

__all__ = ["Vec", "dot", "unit_x"]


def unit_x() -> Vec:
    return Vec(1.0, 0.0)
