"""Outside the cycle: a base class and the objects run_all calls."""


class Item:
    def m(self) -> None:
        print("item")


items: list[Item] = []


def run_all() -> None:
    for it in items:
        it.m()
