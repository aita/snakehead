# SPDX-License-Identifier: MIT
# snakehead: dynamic
# hasattr() of the special names that every value of a kind has, and __self__ of a method read as a value.
from dataclasses import dataclass
from typing import NamedTuple


class C:
    k = 1

    def m(self):
        return self.k


@dataclass
class D:
    x: int = 1


class NT(NamedTuple):
    a: int = 1


class Slots:
    __slots__ = ("a",)


class Wrong(Exception):
    pass


def f():
    return 1


def g():
    yield 1


NAMES = [
    "__doc__",
    "__dict__",
    "__module__",
    "__class__",
    "__call__",
    "__code__",
    "__name__",
    "__func__",
    "__self__",
    "__eq__",
    "__mro__",
]
NAMES += [
    "__dataclass_fields__",
    "__match_args__",
    "__len__",
    "__iter__",
    "__next__",
    "__none_such__",
]
c = C()
for what, v in [
    ("f", f),
    ("c.m", c.m),
    ("C.m", C.m),
    ("append", [].append),
    ("upper", str.upper),
    ("C", C),
    ("int", int),
    ("c", c),
    ("g()", g()),
    ("D", D),
    ("D()", D()),
    ("NT()", NT()),
    ("Slots()", Slots()),
    ("Wrong()", Wrong()),
    ("ValueError()", ValueError()),
    ("iter", iter([1])),
    ("map", map(str, [1])),
    ("1", 1),
    ("'s'", "s"),
    ("[]", []),
    ("{}", {}),
    ("None", None),
]:  # fmt: skip
    print(what, " ".join(str(int(hasattr(v, n))) for n in NAMES))

xs = [1, 2]
it = iter(xs)
print(xs.append.__self__ is xs, it.__next__.__self__ is it, c.m.__self__ is c)
for v, n in [(c, "__dict__"), (f, "__code__"), (C, "__mro__"), (c, "none_such")]:
    try:
        getattr(v, n)
    except AttributeError as e:
        print(e)
    except TypeError:
        pass  # (not built yet: no AttributeError, which a program would take for its absence)
