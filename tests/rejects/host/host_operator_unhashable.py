# error: 6:12: a Vec is unhashable (CPython: TypeError: unhashable type: 'Vec')
from vectors import Vec


def main(v: Vec) -> None:
    print({v: 1})
