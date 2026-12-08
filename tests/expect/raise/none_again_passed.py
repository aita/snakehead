# expect: TypeError: field 'item' of 'Holder': expected Item, got NoneType
"""SPEC.md 4.3 row 11: a field tested `is not None` that a call set to None again, only passed on
(CPython would pass the None on): a catchable TypeError where it is read (snakehead::not_none).
Read for an attribute it is CPython's AttributeError (tests/cases/none_again_attribute.py)."""


class Item:
    pass


class Holder:
    def __init__(self) -> None:
        self.item: Item | None = Item()

    def clear(self) -> None:
        self.item = None


def keep(i: Item) -> None:
    print("kept", type(i).__name__)


def main() -> None:
    h = Holder()
    if h.item is not None:
        h.clear()
        keep(h.item)


if __name__ == "__main__":
    main()
