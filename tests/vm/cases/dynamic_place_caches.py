# SPDX-License-Identifier: MIT
# snakehead: mode=python
# One place of the program meets objects of many kinds in shuffled orders: what the place keeps of the class it saw last must
# never answer for another one, nor for an object that has an attribute of its own.
import random
from dataclasses import dataclass
from enum import Enum, IntEnum
from typing import Any, NamedTuple


class Plain:
    kind = "plain"

    def __init__(self, x):
        self.x = x
        self.y = x * 2

    def get(self):
        return ("get", self.x)

    def put(self, a, b=5):
        return ("put", self.x, a, b)


class Ops(Plain):
    kind = "ops"

    def __add__(self, o):
        return ("add", self.x)

    def __radd__(self, o):
        return ("radd", self.x)

    def __lt__(self, o):
        return True

    def __eq__(self, o):
        return True

    def __hash__(self):
        return 5

    def __len__(self):
        return self.x

    def __bool__(self):
        return False

    def __getitem__(self, i):
        return ("item", self.x, i)

    def __setitem__(self, i, v):
        self.y = (i, v)

    def __contains__(self, v):
        return v == 3

    def __call__(self, v):
        return ("call", self.x, v)

    def __neg__(self):
        return ("neg", self.x)


class Sub(Ops):
    """Its __radd__ goes before the __add__ of an Ops"""

    def get(self):
        return ("sub get", self.x)

    def __radd__(self, o):
        return ("sub radd", self.x)


class Heir(Ops):
    pass


class Warm(Plain):
    pass


class Declines:
    y = "of the class"

    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return NotImplemented

    def __radd__(self, o):
        return NotImplemented

    def __eq__(self, o):
        return NotImplemented

    def __lt__(self, o):
        return NotImplemented


class InPlace:
    def __init__(self, x):
        self.x = x

    def __iadd__(self, o):
        self.x = (self.x, "iadd")
        return self

    def __add__(self, o):
        return ("not in place", self.x)


class Loose:
    """Methods whose arguments need binding"""
    y = 3

    def __init__(self, x):
        self.x = x

    def get(self, *rest):
        return ("loose get", self.x, rest)

    def put(self, a, *, b=1):
        return ("loose put", self.x, a, b)

    def __getitem__(self, i):
        if i > 3:
            raise IndexError(i)
        return ("loose item", i)

    def __call__(self, *a, **k):
        return ("loose call", a, sorted(k))


class Props:
    def __init__(self, x):
        self.inner = x

    @property
    def x(self):
        return ("property", self.inner)

    @property
    def y(self):
        return self.inner

    @y.setter
    def y(self, v):
        self.inner = ("set", v)

    def get(self):
        return self.x


class Typed:
    x: int
    y: str

    def __init__(self, x: int) -> None:
        self.x = x
        self.y = "typed"

    def get(self) -> int:
        return self.x + 1

    def __add__(self, o: Any) -> int:
        return self.x + 100


@dataclass(frozen=True)
class Frozen:
    x: Any
    y: Any

    def get(self):
        return ("frozen get", self.x)

    def __add__(self, o):
        return Frozen(self.x, "sum")


@dataclass
class Data:
    x: Any
    y: Any


@dataclass(order=True)
class Ordered:
    x: Any
    y: Any


class Named(NamedTuple):
    x: Any
    y: Any

    def get(self):
        return ("named get", self.x)


class NamedOps(NamedTuple):
    x: Any
    y: Any

    def __add__(self, o):
        return ("named add", self.x)


class Colour(Enum):
    RED = 1
    BLUE = 2


class Level(IntEnum):
    LOW = 1
    HIGH = 2


def function(v):
    return ("function", v)


def shown(v):
    if isinstance(v, (int, str, float, tuple, type(None))) and not isinstance(v, (Named, NamedOps, Level)):
        return repr(v) if not isinstance(v, tuple) else "(" + ", ".join([shown(e) for e in v]) + ")"
    return type(v).__name__


def read_x(o):
    return o.x


def read_y(o):
    return o.y


def read_kind(o):
    return o.kind


def warm_get(o):
    return o.get()


def takes_none(o):
    """Those that take no attribute here, or raise another error than CPython's"""
    if isinstance(o, (Ops, Loose)):
        return False
    if isinstance(o, range):
        return True
    return callable(o)


def write_y(o):
    if takes_none(o):
        return "none"
    o.y = "written"
    return o.y


def write_new(o):
    if takes_none(o) or isinstance(o, (Data, Ordered)):
        return "none"
    o.fresh = 12
    return o.fresh


def call_get(o):
    return o.get()


def call_put(o):
    return o.put(1, 2)


def call_put_short(o):
    return o.put(1)


def add_int(o):
    return o + 1


def add_to_int(o):
    return 1 + o


def add_self(o):
    return o + o


def add_in_place(o):
    o += 2
    return o


def add_ops(o):
    return Ops(9) + o


def add_to_heir(o):
    return o + Heir(8)


def equal(o):
    return o == 1


def equal_self(o):
    return o == o


def not_equal(o):
    return o != 1


def less(o):
    return o < o


def less_int(o):
    return o < 1


def size(o):
    return len(o)


def truth(o):
    return "true" if o else "false"


def item(o):
    return o[0]


def store(o):
    o[0] = 4
    return o[0]


def inside(o):
    return 3 in o


def call(o):
    return o(6)


def negated(o):
    return -o


def by_name(o):
    return getattr(o, "g" + "et")()


PLACES = [read_x, read_y, read_kind, write_y, write_new, call_get, call_put, call_put_short, add_int, add_to_int, add_self, add_in_place,
          add_ops, add_to_heir, equal, equal_self, not_equal, less, less_int, size, truth, item, store, inside, call, negated, by_name]


def objects():
    own = Plain(20)
    own.get = lambda: "its own get"   # (hides the class's method)
    own.kind = "its own kind"
    own.put = function
    late = Plain(21)
    late.extra = 1   # (attributes of its own, none of these names)
    called = Ops(22)
    called.__add__ = function   # (an operator asks the class)
    called.__call__ = function
    return [Plain(1), own, late, called, Ops(2), Ops(3), Sub(4), Heir(5), Declines(6), InPlace(7), Loose(8), Props(9), Typed(10), Frozen(11, 1),
            Frozen(1.5, None), Data(12, 1), Ordered(13, 1), Named(14, 1), NamedOps(15, 1), Colour.RED, Level.HIGH, 7, 2.5, True, "text", None,
            [1, 2, 3], {0: 1, 3: 4}, (3, 4), {3}, function, own.put, Plain(3).get, b"ab", range(3)]


def tried(place, o):
    try:
        return shown(place(o))
    except (TypeError, AttributeError, KeyError, IndexError) as e:
        return type(e).__name__


def total(text):
    n = 0
    for c in text:
        n = (n * 31 + ord(c)) % 1000003
    return n


def main():
    rng = random.Random(4)
    for place in PLACES:   # each kind in turn, twice
        for o in objects():
            print(place.__name__, "callable" if callable(o) else type(o).__name__, tried(place, o), tried(place, o))
    for turn in range(3):   # one order of the objects and of the places
        them = objects()
        rng.shuffle(them)
        places = PLACES[:]
        rng.shuffle(places)
        told = []
        for place in places:
            for o in them:
                told.append(tried(place, o))
        print(turn, total(" ".join(told)))
    first, second = Warm(1), Warm(2)   # an attribute that hides a method, set after many calls of one place
    n = 0
    for i in range(300):
        n += warm_get(first)[1] + warm_get(second)[1]
        if i == 200:
            second.get = lambda: ("own", 1000)
    print(n, warm_get(first), warm_get(second), warm_get(Warm(3)))
    for turn in range(30):   # a class attribute that changes between two reads of one place
        o = Plain(turn)
        before = o.kind
        Plain.kind = "changed " + str(turn)
        print(before, o.kind, Ops(1).kind, read_kind(Heir(2)), read_kind(o))


main()
