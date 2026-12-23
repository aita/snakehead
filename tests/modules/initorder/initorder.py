"""Module variables in CPython's order (COMPILER.md, "Module variables"): a method reads the
module's variable, not its own field or method of the same name; a module whose top raised is
imported again; a Final computed from a variable is a variable; a variable holding a function
is called; statements after the main guard run after the call it makes. A Final computed from
another module's variable is a variable too. A function value is followed where it is called,
not where it is made: a table of functions reading variables assigned after the table. Keys
call __hash__ and __eq__, a sort with a key compares the keys, and a value put in a dict calls
nothing. A union holding None starts as None, a frozenset as null. A local variable's
annotation naming a class defined later is not a use (CPython never evaluates it). A module that
a function imports has run for what that function calls."""
from collections.abc import Callable
from typing import Final

import sizes
from sizes import SIZE
from state import Flaky

name = "module"
count: list[int] = [1, 2, 3]
BASE: int = 3
NEXT: Final = BASE + 1
PICK: Callable[[int], int] = lambda n: n * 2
DOUBLE: Final = SIZE * 2
TRIPLE: Final = sizes.SIZE * 3
NOTHING: list[int] | None = None
KINDS: frozenset[str] = frozenset(["a", "b"])


class Box:
    def __init__(self, name: str) -> None:
        self.name = name

    def show(self) -> str:
        return name + "/" + self.name

    def count(self) -> int:
        return len(count)


class Point:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Point) and self.v + len(ORIGIN) == other.v + len(ORIGIN)

    def __hash__(self) -> int:
        return self.v


def helper() -> int:
    return len(LATE)


HANDLERS: dict[str, Callable[[], int]] = {"a": lambda: len(STATE)}
CALLBACKS: list[Callable[[], int]] = [helper]
ONE = Point(1)
BY_NAME = {"one": ONE}
SORTED = sorted([Point(2), ONE], key=lambda p: p.v)
STATE: list[int] = [1, 2]
LATE: list[int] = [3, 4, 5]
ORIGIN: list[int] = [0]
FROM_HANDLER: int = HANDLERS["a"]()
FROM_CALLBACK: int = CALLBACKS[0]()


def no_later() -> int:
    found: Later | None = None
    return 0 if found is None else 1


NO_LATER = no_later()


class Later:
    pass


def load() -> int:
    import flaky

    return flaky.VALUE


def late_count() -> int:
    import late

    return late.count()


LATE_COUNT = late_count()


def log(what: str) -> int:
    print("top:", what)
    return len(what)


def main() -> None:
    box = Box("field")
    print(box.show(), box.count())
    print(NEXT, PICK(NEXT))
    print(DOUBLE, TRIPLE, NOTHING, sorted(KINDS))
    print(FROM_HANDLER, FROM_CALLBACK, BY_NAME["one"] == ONE, [p.v for p in SORTED], NO_LATER)
    try:
        load()
    except Flaky:
        print("the first import failed")
    print(load(), load())
    print(LATE_COUNT, late_count())


if __name__ == "__main__":
    main()
AFTER = log("after the main guard")
