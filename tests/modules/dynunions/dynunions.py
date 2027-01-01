# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Functions and a class of a typed module with union parameters, called through values: an argument
# that is no member is refused before the body runs, which CPython finds where the body uses it (the
# VM called a method of a class the object is not of, and stopped)
import unions


class Mine:
    def __init__(self):
        self.n = "3"


def attempt(f, *a, **k):
    try:
        print(f(*a, **k))
    except (TypeError, AttributeError):
        print("refused")


def main():
    fs = [unions.number, unions.half, unions.named, unions.maybe]
    for v in (3, "s", None, 1 << 80):
        attempt(fs[0], v)
    for v in (3, 2.5, "s"):
        attempt(fs[1], v)
    bad = [1, 1.5, True, 1 << 80, [1], (1,), {"a": 1}, {1}, b"x", print, main, unions.B, Mine(), Mine]
    for f in fs[2:]:
        for v in bad:
            attempt(f, v)
    attempt(fs[2], None)
    attempt(fs[3], "s")
    attempt(fs[3], unions.B())
    made = unions.Made
    for v in bad:
        attempt(made, v)
        attempt(made, "s", y=[v])


main()
