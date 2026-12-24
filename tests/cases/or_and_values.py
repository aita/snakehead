# SPDX-License-Identifier: MIT
# `a or b` and `a and b` as values: the operand that decides, evaluated once, of the types a
# conditional expression joins; an optional one narrowed (`s or "default"`), an empty literal typed.
class C:
    def __init__(self, n: int, next: "C | None" = None) -> None:
        self.n = n
        self.next = next
        self.tags: list[str] = []


class Sized:
    def __init__(self, n: int) -> None:
        self.n = n

    def __len__(self) -> int:
        return self.n


calls: list[str] = []


def get(xs: list[int]) -> list[int]:
    calls.append("get")
    return xs


def text(s: str | None, d: str = "dflt") -> str:
    return s or d


def num(n: int | None) -> int:
    return n or 7


def node(c: C | None) -> C:
    return c or C(99)


def first(a: str, b: str, c: str) -> str:
    return a or b or c


def last(a: str, b: str, c: str) -> str:
    return a and b and c


def both(xs: list[int], ys: list[int]) -> list[int]:
    return xs and ys


def boolean(a: int, b: int) -> bool:
    return a > 1 or b > 1


def name_len(c: C | None) -> int:
    r = c and c.next
    return -1 if r is None else r.n


def sized(a: Sized, b: Sized) -> int:
    return (a or b).n


def main() -> None:
    print(text(None), text(""), text("x"), text(None, "q"))
    print(num(None), num(0), num(3))
    k = C(1)
    print(node(None).n, node(k) is k)
    print(first("", "", "c"), first("", "b", "c"), first("a", "b", "c"), repr(first("", "", "")))
    print(last("a", "b", "c"), repr(last("a", "", "c")), repr(last("", "b", "c")))
    print(both([], [1]), both([1], [2]), both([1], []))
    print(boolean(1, 2), boolean(0, 0))
    print(name_len(None), name_len(k), name_len(C(1, C(5))))
    print(sized(Sized(0), Sized(2)), sized(Sized(3), Sized(2)))
    print(get([]) or [8], get([4]) or get([5]), calls)
    xs = get([]) or []
    xs.append(1)
    print(xs, calls)
    d: dict[str, int] = {}
    e = d or {"a": 1}
    e["b"] = 2
    print(e, d, (0.0 or 1.5), (2 and 3), (0 and 3))
    k.tags = k.tags or ["t"]
    k.tags += k.tags and ["u"]
    print(k.tags, [x or -1 for x in [0, 1, 2]], {n: (n or "none") for n in ["", "z"]})
    t = (1, 2) if k.tags or d else (3, 4)
    print(t)
    if not (xs or d) or (k.n and xs):
        print("cond")
    while (xs and xs.pop()):
        print("popped", xs)


main()
