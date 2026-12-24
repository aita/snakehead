"""`is` and `is not` between lists, dicts, sets and bytearrays: the same object, not an equal one;
a field, an item, one narrowed from None, a module's."""
from dataclasses import dataclass, field

EMPTY: list[int] = []


@dataclass
class Box:
    items: list[int] = field(default_factory=list)
    names: dict[str, int] | None = None


def grown(xs: list[int], n: int) -> list[int]:
    return xs + [n] if n > 0 else xs


def pick(xs: list[int] | None, ys: list[int]) -> bool:
    return xs is not None and xs is ys


def named(box: Box, d: dict[str, int]) -> bool:
    names = box.names
    return names is not None and names is d


def main() -> None:
    a = [1, 2]
    b = [1, 2]
    c = a
    print(a is b, a is not b, a == b, a is c, c is not a)
    print(grown(a, 0) is a, grown(a, 1) is a, grown(EMPTY, 0) is EMPTY)
    box = Box(a)
    print(box.items is a, box.items is b, Box().items is Box().items)
    rows = [a, b, a]
    print([r is a for r in rows], rows[0] is rows[2], rows[0] is rows[1])
    print(pick(None, a), pick(a, a), pick(b, a))
    d = {"x": 1}
    print(named(box, d))
    box.names = d
    print(named(box, d), named(box, dict(d)), d is dict(d), d is not d.copy())
    s = {1, 2}
    t = s
    t |= {3}
    u = t | {4}
    print(s is t, u is t, s)
    raw = bytearray(b"ab")
    raw2 = raw
    raw2 += b"c"
    print(raw is raw2, raw is bytearray(raw), raw)
    if a is not b and a is c:
        print("branch")
    c += [3]
    print(c is a, a)
    c = c + [4]
    print(c is a, a)


if __name__ == "__main__":
    main()
