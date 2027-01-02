# SPDX-License-Identifier: MIT
# snakehead: mode=python
# xs += b and xs *= b of a list: b's __radd__ or __rmul__ is asked first, then the list itself, by b's __index__


class Both:
    def __rmul__(self, o):
        return 42

    def __radd__(self, o):
        return "added to " + str(o)

    def __index__(self):
        return 3


class Declines:
    def __rmul__(self, o):
        print("asked", o)
        return NotImplemented

    def __radd__(self, o):
        print("asked", o)
        return NotImplemented

    def __index__(self):
        return 2

    def __iter__(self):
        return iter("ab")


class Raises:
    def __rmul__(self, o):
        raise ValueError("no product")

    def __index__(self):
        return 2


class Index:
    def __index__(self):
        return 2


class Neither:
    pass


def times(x, b):
    x *= b
    return x


def plus(x, b):
    x += b
    return x


class Held:
    def __init__(self):
        self.ints = [1, 2]


for b in [
    Both(),
    Declines(),
    Raises(),
    Index(),
    Neither(),
    2,
    True,
    -1,
    1.5,
    "s",
    None,
]:
    for make in (
        lambda: [2],
        lambda: [],
        lambda: ["a", None],
        lambda: Held().ints,
        lambda: (1, 2),
        lambda: "xy",
        lambda: bytearray(b"z"),
    ):
        for f in (times, plus):
            x = make()
            try:
                r = f(x, b)
                print(
                    type(b).__name__,
                    f.__name__,
                    r,
                    x,
                    r is x and isinstance(x, (list, bytearray)),
                )
            except (TypeError, ValueError) as e:
                print(type(b).__name__, f.__name__, type(e).__name__, e, x)
