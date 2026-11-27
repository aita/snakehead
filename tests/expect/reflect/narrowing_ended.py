# expect: AttributeError
# expect-line: 26
# expect-cpython: AttributeError
"""4.5 (the review's test): a reflective write ends the narrowing of fields, as a call does.
h.item was tested `is not None`; setattr() by name sets it to None; the read after reads the
field again (snakehead::not_none), which faults where CPython raises AttributeError, at the same
line."""
from typing import Any


class Item:
    def __init__(self) -> None:
        self.n = 1


class Holder:
    def __init__(self) -> None:
        self.item: Item | None = Item()


def main() -> None:
    h = Holder()
    nothing: Any = None
    if h.item is not None:
        setattr(h, "it" + "em", nothing)
        print(h.item.n)


if __name__ == "__main__":
    main()
