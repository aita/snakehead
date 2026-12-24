"""Sequence patterns on an object: a list and a tuple match, a str, a bytes and an object do not."""
from typing import Any, NamedTuple


class P(NamedTuple):
    x: int
    y: str


class Other:
    pass


def shown(o: object) -> str:
    match o:
        case int(n):
            return str(n)
        case str(s):
            return repr(s)
        case float(x):
            return str(x)
        case bytes(b):
            return repr(b)
        case []:
            return "[]"
        case [a]:
            return f"[{shown(a)}]"
        case [a, *rest]:
            return f"{shown(a)}, " + shown(rest)
        case {"k": [p, q]}:
            return f"map {shown(p)} {shown(q)}"
        case _:
            return "other"


def kind(o: object) -> str:
    match o:
        case [int(a), str(b)]:
            return f"pair {a + 1} {b.upper()}"
        case (int(x), [int(y), *_]):
            return f"nested {x + y}"
        case [*_, None]:
            return "ends in None"
        case [(str() | bytes()) as s, _, *more] if len(more) < 2:
            return f"{isinstance(s, str)} {len(more)}"
        case [_, _, _]:
            return "three"
        case [*all_]:
            return f"any {len(all_)}"
    return "no sequence"


def walk(x: Any) -> int:
    match x:
        case []:
            return 0
        case [first, *rest]:
            return walk(first) + walk(rest)
        case int(n):
            return n
        case _:
            return 100


print(shown([]), shown([1]), shown([1, "a", 2.5]), shown((1, 2, 3)), shown("abc"), shown(b"ab"), shown(Other()), shown(None))
print(shown({"k": (1, 2)}), shown({"k": [1]}), shown([[1, 2], ("x",)]))
vs: list[object] = [[1, "z"], (1, "z"), [1, [2, 3, 4]], (1, (2, 3)), [4, 4, 4, None], [5, None], ["a", 1], ["b", 1, 2, 3, 4], [1, 2, 3], "ab", None, [], (), P(3, "w"), Other()]
for v in vs:
    print(kind(v))
print(walk([1, [2, 3, [4]], (5, 6), "s"]))
