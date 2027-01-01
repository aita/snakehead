# snakehead: mode=python
"""cls.x in the class methods of dynamic code: read in the class that `cls` is, and set in a class that none derives from."""


class Counter:
    total = 0
    label = "c"

    @classmethod
    def add(cls, by=1):
        cls.total += by
        cls.label = cls.label + "+"
        return cls.total

    @classmethod
    def reset(cls):
        cls.total, cls.label = 0, "again"


class Single:
    _one = None

    @classmethod
    def get(cls):
        if cls._one is None:
            cls._one = cls()
        return cls._one


class Registry:
    entries = {}
    tag = "R"

    @classmethod
    def add(cls, key):
        cls.entries[key] = cls.tag

    @classmethod
    def show(cls):
        return cls.__name__, cls.tag, sorted(cls.entries.items())

    @classmethod
    def missing(cls):
        return cls.nothing


class Shares(Registry):
    tag = "S"


class Own(Registry):
    entries = {}


def main():
    print(Counter.add(), Counter.add(4), Counter.total, Counter().label)
    Counter.reset()
    print(Counter.total, Counter.label)
    print(Single.get() is Single.get(), type(Single._one).__name__)
    Registry.add(1)
    Shares.add(2)
    Own.add(3)
    print(Registry.show(), Shares.show(), Own.show(), Shares.entries is Registry.entries)
    try:
        Own.missing()
    except AttributeError as e:
        print(e)


if __name__ == "__main__":
    main()
