# error: 6:12: == on Vec | None is not supported yet
from vectors import Vec


def same(a: Vec | None, b: Vec) -> bool:
    return a == b
