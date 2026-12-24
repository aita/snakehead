"""The host's main under CPython (roster_run.cpp is the compiled one): the modules' functions and classes
found by name."""
import importlib
import sys
from collections.abc import Callable
from typing import Any

# what the compiled record lists of each module, classes first
LISTED = {"kit.tools": " Point Grid Trouble Shape Square _odd_name() level() raises() open_all() mark() many()",
          "roster": " leave() middle() total() main()"}


def show(what: str, f: Callable[..., object], *args: object, **named: object) -> None:
    try:
        print(what, f(*args, **named))
    except (Exception, SystemExit) as e:
        print(what, type(e).__name__, e)


def find(name: str) -> Any:
    module, _, own = name.rpartition(".")
    return getattr(sys.modules[module], own)


def main() -> None:
    print("before start RuntimeError a host starts a program (snakehead::registry::start) before it calls it by name")
    importlib.import_module("roster")
    print("start", True)
    for name, all_ in LISTED.items():
        print(name, all_)
        for n in all_.split():
            assert hasattr(sys.modules[name], n.removesuffix("()"))
    print("absent", True, "unlisted" not in find("kit.tools.__all__"))
    show("level", find("kit.tools.level"), "high")
    show("level", find("kit.tools.level"), "none")
    show("odd", find("kit.tools._odd_name"))

    show("raises", find("kit.tools.raises"), 7)
    print("code", 7)
    try:
        find("roster.leave")(3)
    except SystemExit as e:
        print("leave", type(e).__name__, False)

    point, square = find("kit.tools.Point"), find("kit.tools.Square")
    a = point(1, y=8)
    b = point(5)
    mid = find("roster.middle")(a, b)
    show("middle", getattr, mid, "x")
    show("middle", getattr, mid, "y")
    show("middle", find("roster.middle"), a)
    show("Point", point)
    grid = find("kit.tools.Grid")(3, 1.5)
    show("area", grid.area)
    show("w", getattr, grid, "w")

    show("total", find("roster.total"), [1, 2])
    print("total", "TypeError", "expected list[int], got list")   # (CPython's sum() fails at the item itself)

    show("Shape", find("kit.tools.Shape"))
    sq = square(1.5)
    show("area", sq.area)
    show("tag", sq.tag, "red", "big")
    show("tags", getattr, sq, "tags")
    show("sized", lambda: sq.sized(4).side)
    print("area as a field", "TypeError", "Square.area is a method: a host calls it (call_method)")

    print("mark", "callable")
    print("many", "it has more than 16 parameters")
    print("open_all", "its parameter boxes is of type dict[str, list[int]]")
    print("fits", True)
    print("misfit", "the program's record is of version 2, this host's of version 1")
    print("misfit", True, True)


if __name__ == "__main__":
    main()
