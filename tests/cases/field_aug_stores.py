"""Augmented assignments to fields, module variables and closure cells: an immutable value (str,
bytes, tuple, frozenset) is a new object stored back (through the store entry, SPEC.md 5.3 T7), a
mutable one (a list, a bytearray) changes in place, so an alias sees the change."""


class Box:
    def __init__(self) -> None:
        self.s = "a"
        self.b = b"x"
        self.t: tuple[int, ...] = (1,)
        self.fs: frozenset[int] = frozenset({1})
        self.ba = bytearray(b"q")
        self.l: list[int] = [1]


name = "m"
parts: list[str] = []


def main() -> None:
    box = Box()
    ba, l = box.ba, box.l
    box.s += "b" * 2
    box.b += b"y"
    box.t += (2, 3)
    box.fs |= frozenset({2})
    box.ba += b"r"
    box.l += [2]
    print(box.s, box.b, box.t, sorted(box.fs))
    print(ba, l)
    global name
    name += "n"
    parts.append(name)
    print(name, parts)
    text = "c"
    data = bytearray(b"d")
    alias = data

    def grow() -> None:
        nonlocal text, data
        text += "!"
        data += b"e"

    grow()
    grow()
    print(text, data, alias)


main()
