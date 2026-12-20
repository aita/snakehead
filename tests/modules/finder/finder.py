"""reflect.find_type across modules ("addons.Upper"), the classes it finds constructed, and their
methods read by name with reflect.method; typing.get_type_hints of a class of another module."""
from typing import get_type_hints

from addons import Plugin, Settings
from snakehead import reflect


def load(name: str) -> None:
    try:
        t = reflect.find_type(name, Plugin)
    except TypeError as e:
        print("TypeError:", e)
        return
    if t is None:
        print(name, "not found")
        return
    p = t(3)
    print(name, t.__name__, t.__module__, p.run())
    try:
        shout = reflect.method(p, "shout", str, str)
        print(shout("hi"))
    except AttributeError as e:
        print("AttributeError:", e)


def main() -> None:
    for name in ["addons.Upper", "addons.Plugin", "Plugin", "addons.Settings", "addons.DEFAULT", "addons.Nothing", "finder.Plugin"]:
        load(name)
    print(get_type_hints(Settings))


if __name__ == "__main__":
    main()
