"""Constants of a class of another module, read there through an object whose class is this
module's."""
import plugin
from plugin import Plugin


class Loud(Plugin):
    name = "loud"
    tags = ["x", "y"]


class Louder(Loud):
    priority = Loud.priority + plugin.Plugin.VERSION
    lookup = {**Plugin.lookup, "louder": 2}


def main() -> None:
    plugins: list[Plugin] = [Plugin(), Loud(), Louder()]
    for p in plugins:
        print(p.line(), p.key(), p.name, type(p).name)
    print(plugin.Plugin.lookup, Louder.lookup, Loud.VERSION, Louder.tags, Louder.name)
    Plugin.tags.append("late")
    print(plugin.Plugin.tags, Plugin().line())


if __name__ == "__main__":
    main()
