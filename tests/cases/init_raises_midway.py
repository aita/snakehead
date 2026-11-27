"""An __init__ that raises a user exception part way, caught by the caller (the object is
made in two phases). What CPython shows stays visible: the object the __init__ appended to a
list before it raised, with the fields set before the raise (a field's first value, a list it
had appended to), including a subclass whose override, called from the base's __init__,
raises, and a field the subclass set before super().__init__(). Then many such objects, most
of them garbage, a few still held by the list, while the collector runs."""


class Refused(Exception):
    def __init__(self, why: str) -> None:
        super().__init__()
        self.why = why


class Part:
    def __init__(self, name: str, size: int, seen: list["Part"]) -> None:
        self.name = name
        self.size = 0
        self.parts: list[int] = []
        seen.append(self)
        self.parts.append(size)
        self.size = self.check(size)
        self.name = name + "!"

    def check(self, size: int) -> int:
        if size < 0:
            raise Refused("negative " + self.name)
        return size


class Strict(Part):
    def __init__(self, name: str, size: int, seen: list["Part"]) -> None:
        self.limit = 10
        super().__init__(name, size, seen)
        self.limit = 20

    def check(self, size: int) -> int:
        if size > self.limit:
            raise Refused("too big " + self.name)
        return size * 2


def build(name: str, size: int, seen: list[Part]) -> Part:
    if name.startswith("s"):
        return Strict(name, size, seen)
    return Part(name, size, seen)


def main() -> None:
    seen: list[Part] = []
    for name, size in [("a", 1), ("b", -1), ("s1", 3), ("s2", 30), ("c", 2)]:
        try:
            p = build(name, size, seen)
            print("made", p.name, p.size, p.parts)
        except Refused as e:
            print("refused", e.why)
    for p in seen:
        print(p.name, p.size, p.parts)
    strict = [p for p in seen if isinstance(p, Strict)]
    print([s.limit for s in strict])
    seen.clear()
    refused = 0
    for i in range(20000):
        try:
            build("s" + str(i), i % 40, seen)
        except Refused:
            refused += 1
        if i % 100 != 0:
            seen.pop()
    print(len(seen), refused, sum(p.size for p in seen), sum(len(p.parts) for p in seen))


if __name__ == "__main__":
    main()
