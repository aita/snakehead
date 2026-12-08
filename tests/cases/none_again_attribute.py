"""SPEC.md 4.3 row 11: a field tested `is not None` that a call set to None again, then read for
an attribute or a method, or to store an attribute: CPython's AttributeError, with its message,
catchable."""


class Item:
    def __init__(self, name: str) -> None:
        self.name = name

    def describe(self) -> str:
        return "item " + self.name


class Holder:
    def __init__(self) -> None:
        self.item: Item | None = Item("a")

    def clear(self) -> None:
        self.item = None


def main() -> None:
    h = Holder()
    if h.item is not None:
        print(h.item.name)
        h.clear()
        try:
            print(h.item.name)
        except AttributeError as e:
            print("AttributeError:", e)
    h.item = Item("b")
    if h.item is not None:
        print(h.item.describe())
        h.clear()
        try:
            print(h.item.describe())
        except AttributeError as e:
            print("AttributeError:", e)
    h.item = Item("c")
    if h.item is not None:
        h.clear()
        try:
            h.item.name = "d"
        except AttributeError as e:
            print("AttributeError:", e)


if __name__ == "__main__":
    main()
