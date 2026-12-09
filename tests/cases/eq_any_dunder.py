"""An __eq__ (and __ne__) whose other is Any, as an object's is: called by == and != (!=
calls the class's own __ne__), by a set's and a dict's lookups (in, discard, get, d[k]), by in,
index(), count() and remove() on a list, and by a dataclass's generated __eq__ on a field.
"""
from dataclasses import dataclass
from typing import Any


class Key:
    def __init__(self, v: int) -> None:
        self.v = v

    def __hash__(self) -> int:
        return self.v % 3

    def __eq__(self, other: Any) -> bool:
        if isinstance(other, Key):
            return self.v == other.v
        return False


class Ne(Key):
    def __ne__(self, other: Any) -> bool:
        print("ne called")
        if isinstance(other, Key):
            return self.v != other.v
        return True


@dataclass
class Box:
    k: Key


def main() -> None:
    a = Key(1)
    b = Key(1)
    c = Key(2)
    print(a == b, a == c, a != b, a != c)
    s = {a}
    print(b in s, c in s)
    s.discard(b)
    print(len(s))
    d = {a: 1}
    print(b in d, d[b], d.get(b), len(d))
    d[b] = 2
    print(len(d), d[a])
    xs = [a, c]
    print(b in xs, xs.index(b), xs.count(b))
    xs.remove(b)
    print(len(xs), xs[0].v)
    n1 = Ne(1)
    n2 = Ne(1)
    print(n1 != n2, n1 == n2)
    print(Box(a) == Box(b), Box(a) == Box(c), Box(a) != Box(b))
    print(Box(a) in [Box(b)], [a] == [b], (a, 1) == (b, 1), {1: a} == {1: b})


main()
