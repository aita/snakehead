"""`x or y` and `x and y` as values: the operand that decides, evaluated once."""

from collections.abc import Callable


class Named:
    def __init__(self, name: str | None) -> None:
        self.name = name

    def label(self) -> str:
        return self.name or "unnamed"


def said(s: str) -> str:
    print("said", repr(s))
    return s


def first(xs: list[int] | None) -> list[int]:
    return xs or [0]


def limit(n: int | None) -> int:
    n = n or 10
    return n


def pick(key: Callable[[str], str] | None, s: str) -> str:
    f = key or str.upper if s == "never" else key
    return f(s) if f is not None else s


class Tree:
    def __init__(self, leaf: Named | None) -> None:
        self.leaf = leaf

    def text(self) -> str:
        if self.leaf:
            return self.leaf.label()
        return "bare"


def found(n: Named | None, s: str | None, k: int | None) -> str:
    if not n:
        return "nothing"
    if s and k:
        return n.label() + s.upper() + str(k + 1)
    if not s:
        return n.label() + " " + repr(s)
    while k is None or k:
        k = (k or 3) - 1
    return n.label() + s + str(k)


def main() -> None:
    print(said("") or said("b") or said("c"))
    print(said("a") or said("b"))
    print(said("a") and said("b"), said("") and said("b"))
    print(Named(None).label(), Named("").label(), Named("n").label())
    print(first(None), first([]), first([3]))
    print(limit(None), limit(0), limit(4))
    x = 0 or 7
    y = x and x + 1
    print(x, y)
    empty: list[int] | None = None
    ys: list[int] = empty or []
    ys.append(1)
    print(ys, empty)
    d: dict[str, int] | None = None
    print((d or {}).get("a", 5))
    n: Named | None = None
    print((n or Named("other")).label())
    name = n.name if n else "none"
    print(name)
    print(Tree(None).text(), Tree(Named("oak")).text())
    print(found(None, None, None), found(Named("a"), None, 1), found(Named("a"), "", 1))
    print(found(Named("a"), "b", 1), found(Named("a"), "b", None), found(Named("a"), "b", 0))
    print(0.0 or 1.5, 2.5 and 3.5)


if __name__ == "__main__":
    main()
