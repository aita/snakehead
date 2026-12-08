# expect: TypeError: find() returned None, but the overload chosen for this call gives Item
"""SPEC.md 4.3 row 12: an overload's implementation returning None where the chosen overload gives
an object: a TypeError at the call (snakehead::overload_not_none)."""
from typing import overload


class Item:
    pass


@overload
def find(key: int) -> Item: ...
@overload
def find(key: str) -> Item | None: ...
def find(key: int | str) -> Item | None:
    return None


def main() -> None:
    i = find(1)
    print(type(i).__name__)


if __name__ == "__main__":
    main()
