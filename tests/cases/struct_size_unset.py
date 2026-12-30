"""The size of a struct.Struct before its __init__ has run: -1, as a subclass's own __init__ can read it."""

import struct


class S(struct.Struct):
    def __init__(self, x: str) -> None:
        print(self.size)
        super().__init__(x)
        print(self.size)


def main() -> None:
    s = S("ih")
    print(s.size, s.pack(1, 2), struct.Struct("i").size)


main()
