# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A value that never fits a hint, under a test that keeps the place from running: no error (Flow.doubt_names). Tests that the
# flow of types does not read, here, in a caller, through a flag, a field, a global, a try whose handler leaves.


def f(n: int) -> int:
    return n


def is_int(x):
    return type(x) is int


def tests(v):
    out = []
    if type(v) is int:
        out.append(f(v))
    if type(v) == int:
        out.append(f(v))
    if v.__class__ is int:
        out.append(f(v))
    if type(v) in (int, bool):
        out.append(f(v))
    if issubclass(type(v), int):
        out.append(f(v))
    if type(v) != str:
        out.append(f(v))
    if not hasattr(v, "upper"):
        out.append(f(v))
    if type(v).__name__ == "int":
        out.append(f(v))
    if isinstance(v, int) or type(v) is bool:
        out.append(f(v))
    if is_int(v):
        out.append(f(v))
    while type(v) is int:
        out.append(f(v))
        break
    out.append(f(v) if type(v) is int else "no")
    out.append(type(v) is int and f(v))
    out.extend([f(x) for x in [v] if type(x) is int])
    return out


def flag(v):
    ok = isinstance(v, int)
    if ok:
        return f(v)
    return "no"


def early(v):
    if type(v) is not int:
        return "no"
    w = v
    return f(w)


def alias(raw):
    if type(raw) is int:
        v = raw
        return f(v)
    return "no"


def guard(v):
    match v:
        case x if type(x) is int:
            return f(x)
        case _:
            return "no"


def tried(v):
    try:
        v + 1
    except TypeError:
        return "no"
    return f(v)


def inner(x):
    return f(x)


def caller(v):
    if type(v) is int:
        return inner(v)
    return "no"


class Holder:
    x: int

    def __init__(self, v):
        self.x = 0
        self.v = v
        self.ok = type(v) is int

    def go(self):
        if self.ok:
            return f(self.v)
        return "no"

    def take(self, n: int) -> int:
        return n


def by_name(o, v):
    if type(v) is int:
        o.x = v
        return o.take(v)
    return o.x


word = "a"


def reads():
    return f(word)


def asks():
    if type(word) is int:
        return reads()
    return "no"


print(tests("a"))
print(flag("a"), early("a"), alias("a"), guard("a"), tried("a"), caller("a"))
print(Holder("a").go(), by_name(Holder("a"), "b"), asks())
