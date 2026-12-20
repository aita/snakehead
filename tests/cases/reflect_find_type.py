"""Reflection's step 4: reflect.find_type(name, C) finds a class of the program by name where it
derives from C (None where there is no such name or module, TypeError for another attribute),
and the class found is constructed by calling it."""
from snakehead import reflect


class Plugin:
    def __init__(self, n: int) -> None:
        self.n = n

    def run(self) -> str:
        return "plugin " + str(self.n)


class Echo(Plugin):
    def run(self) -> str:
        return "echo " + str(self.n)


class Other:
    pass


LIMIT = 3


def helper() -> int:
    return 1


def load(name: str) -> None:
    try:
        t = reflect.find_type(name, Plugin)
    except TypeError as e:
        print("TypeError:", e)
        return
    if t is None:
        print(name, "not found")
    else:
        p = t(7)
        print(name, t.__name__, p.run())


def main() -> None:
    for name in ["Echo", "__main__.Plugin", "Other", "helper", "LIMIT", "Missing", "nomodule.Echo", "__name__", "typing.Any", "Plugin"]:
        load(name)


if __name__ == "__main__":
    main()
