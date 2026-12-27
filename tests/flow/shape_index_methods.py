# SPDX-License-Identifier: MIT
"""__getitem__ and __setitem__ of a class: called where an index is, with ints by what goes through an object that has no
__iter__, and with anything where the object has gone into what is not followed."""
import copy
import json
import operator


class Seen:
    def __init__(self):
        self.log = []

    def __getitem__(self, at):
        self.log.append(type(at).__name__)
        if at == 2:
            raise IndexError(at)
        return at

    def __setitem__(self, at, v):
        self.log.append(type(at).__name__ + type(v).__name__)


class ByInt:
    def __getitem__(self, at):
        return [1, 2, 3][at]


class ByStr:
    def __getitem__(self, at):
        return {"a": 1.5}[at]


class ByBoth:
    def __getitem__(self, at):
        if isinstance(at, tuple):
            return at[0] + at[1]
        return str(at)

    def __setitem__(self, at, v):
        self.last = at
        self.value = v


class Kept(ByBoth):
    pass


class Contained:
    def __getitem__(self, at):
        return [5, 6][at]


class Asked:
    def __getitem__(self, at):
        return [0, 1][at]


class Joined:
    def __getitem__(self, at):
        return ["x", "y"][at]


class Bytes_:
    def __getitem__(self, at):
        return [65, 66][at]


class Spread:
    def __getitem__(self, at):
        return [7, 8][at]


class Unpacked:
    def __getitem__(self, at):
        return [9, 10][at]


class Hidden:
    def __getitem__(self, at):
        return repr(at)

    def __setitem__(self, at, v):
        self.at = at
        self.v = v


class Sliced:
    def __getitem__(self, at):
        return type(at).__name__

    def __setitem__(self, at, v):
        self.at = type(at).__name__
        self.v = v


class Keyed:
    def keys(self):
        return ["k", "l"]

    def __getitem__(self, at):
        return at + "!"


class Dropped:
    def __getitem__(self, at):
        return at

    def __delitem__(self, at):
        self.gone = at


class Library:
    def __getitem__(self, at):
        return at * 2

    def __setitem__(self, at, v):
        self.at = at


class Added:
    def __init__(self):
        self.held = {}

    def __getitem__(self, at):
        return self.held.get(at, 0)

    def __setitem__(self, at, v):
        self.held[at] = v


def anything(x):
    return json.loads(json.dumps([x]))[0]


def index_any(box, k):
    held = {"it": box}
    held["n"] = anything(1)
    return held["it"][k]


def store_any(box, k, v):
    held = [box, anything("s")]
    held[0][k] = v


def takes(a, b):
    return a + b


both = ByBoth()
both["p"] = 1.5
both[1, 2] = "s"
kept = Kept()
kept[None] = b"x"
hidden = Hidden()
store_any(hidden, "deep", 2.5)
sliced = Sliced()
sliced[1:2] = [1]
dropped = Dropped()
del dropped["gone"]
library = Library()
operator.setitem(library, 3.5, 1)
added = Added()
added["n"] += 1
added[4] += 2.5
update = {}
update.update(Keyed())
print([x for x in ByInt()], ByStr()["a"], both[1, 2], both[3], both.last, both.value, kept.last, kept.value)
print(6 in Contained(), 7 not in Contained(), any(Asked()), all(Asked()), "-".join(Joined()), bytes(Bytes_()), takes(*Spread()))
first, second = Unpacked()
print(first, second, index_any(Hidden(), (1, "t")), hidden.at, hidden.v, sliced[::2], sliced.at, sliced.v, update, dropped.gone)
print(operator.getitem(library, "ab"), library.at, added.held, copy.copy(ByInt())[1], ByInt().__getitem__(2), ByBoth.__getitem__(both, 9))
seen = Seen()
seen["A"] = 1
print(list(seen), 1 in seen, seen.log)
