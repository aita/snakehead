"""Reflection (4.5, B2): the receiver of every computed-name operation escapes (getattr,
hasattr, setattr, vars(), snakehead.reflect), so that steps 2 and 3, which run code on it, do not
change which objects live in frames; a value setattr stores escapes too. Run under
AddressSanitizer (detect_stack_use_after_return=1) as every case is."""
from dataclasses import dataclass
from typing import Any

from snakehead import reflect


@dataclass
class Item:
    n: int = 0


class Box:
    def __init__(self) -> None:
        self.held: Any = None


def read(name: str) -> int:
    it = Item(1)   # heap: the receiver of getattr()
    v: Any = getattr(it, name)
    if isinstance(v, int):
        return v
    return 0


def asks(name: str) -> bool:
    it = Item(2)   # heap: the receiver of hasattr()
    return hasattr(it, name)


def stores(name: str) -> int:
    b = Box()   # heap: the receiver of setattr()
    setattr(b, name, Item(3))   # heap: stored by setattr()
    return 0


def typed(name: str) -> float:
    it = Item(4)   # heap: the receiver of reflect.get()
    return reflect.get(it, name, float)


def listed() -> int:
    it = Item(5)   # heap: the receiver of vars()
    k = 0
    for _ in vars(it):
        k += 1
    return k


def handed_back(name: str) -> Any:
    b = Box()   # heap: the receiver of setattr() and getattr()
    setattr(b, name, Item(7))   # heap: stored by setattr(), then returned through a box
    return getattr(b, name)


def plain() -> int:
    it = Item(6)   # frame: read by its field only
    return it.n


def main() -> None:
    print(read("n"), asks("n"), stores("held"), typed("n"), listed(), plain())
    # read after the frames that made them are gone (AddressSanitizer's use-after-return check)
    v = handed_back("held")
    if isinstance(v, Item):
        print(v.n)


if __name__ == "__main__":
    main()
