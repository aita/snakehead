# error: handmade_iter.pyi:15: Shelf.__iter__: a host class has no __iter__ of its own yet
from handmade_iter import Shelf


def main(s: Shelf) -> None:
    print(s)
