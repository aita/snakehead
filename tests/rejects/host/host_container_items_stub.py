# error: handmade_items.pyi:12: Shelf.__getitem__ needs a __len__
from handmade_items import Shelf


def main(s: Shelf) -> None:
    print(s)
