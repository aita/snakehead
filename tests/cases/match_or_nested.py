# SPDX-License-Identifier: MIT
"""| patterns whose alternatives take parts of the subject out: nested class, sequence and
mapping patterns with captures, a | in a |, over a union, a tuple, a list and a dict."""
from dataclasses import dataclass


@dataclass(frozen=True)
class TInt:
    pass


@dataclass(frozen=True)
class TStr:
    pass


@dataclass(frozen=True)
class TList:
    item: "Ty"


@dataclass(frozen=True)
class TFun:
    params: tuple["Ty", ...]
    ret: "Ty"


@dataclass(frozen=True)
class TPair:
    a: "Ty"
    b: "Ty"
    n: int


Ty = TInt | TStr | TList | TFun | TPair


def ints(t: Ty) -> bool:
    match t:
        case TList(TInt()) | TFun(_, TInt()):
            return True
        case _:
            return False


def inner(t: Ty) -> str:
    match t:
        case TInt():
            return "int"
        case TList(TList(x)) | TFun(_, TList(x)) | TPair(TInt(), x, _):
            return "inner " + inner(x)
        case TPair(TList(x), y, n) | TPair(x, TList(y), n) if n > 1:
            return f"pair {inner(x)} {inner(y)} {n}"
        case TPair(TStr() | TList(TStr()), b, 0 | 1) as p:
            return f"strs {inner(b)} {p.n}"
        case (TList(TFun(_, r)) | TFun(_, TFun(_, r))) as whole:
            return f"nested {inner(r)} {isinstance(whole, TList)}"
        case TList(e):
            return "list of " + inner(e)
        case TStr():
            return "str"
        case TFun() | TPair():
            return "other"


def two(a: Ty, b: Ty) -> int:
    match a, b:
        case (TList(TInt()), x) | (x, TList(TInt())):
            return 1 if ints(x) else 2
        case (TInt() | TList(TStr()), TStr() | TFun(_, TStr())):
            return 3
        case _:
            return 0


def both(a: Ty, b: Ty) -> str:
    match a, b:
        case (TList(x), TList(y)) | (TFun(_, x), TFun(_, y)):
            return f"{x == y}"
        case _:
            return "no"


def captured_last(t: Ty) -> int:
    n = 100
    match t:
        case TPair(TList(TInt()), _, n) | TPair(_, TList(TInt()), n):
            pass
        case TPair(_, _, 7):
            n += 1
        case _:
            n = -1
    return n


class Shape:
    def __init__(self, tag: str, at: tuple[int, int], xs: list[int]) -> None:
        self.tag = tag
        self.at = at
        self.xs = xs


class Dot(Shape):
    pass


def shapes(s: Shape | None) -> str:
    match s:
        case Dot(at=(0, y), tag=t) | Shape(at=(y, 0) | (_, y), tag="any" as t):
            return f"any {y} {t}"
        case Shape(at=(0, y), tag=t) | Shape(at=(y, 0), tag=t):
            return f"axis {y} {t}"
        case Shape(xs=[first, *_, last]) | Shape(xs=[first as last]):
            return f"ends {first} {last}"
        case None | Shape(xs=[]):
            return "nothing"
    return "never"


def table(d: dict[str, list[int]]) -> list[int]:
    out: list[int] = []
    match d:
        case {"a": [x, y]} | {"b": [y, x]}:
            out = [x, y]
        case {"a": [x]} | {"b": [x], "c": _} if x > 5:
            out = [x]
        case {"c": rest} | {"d": [_, *rest]}:
            out = rest
    return out


def loop(ts: list[Ty]) -> list[str]:
    out = []
    for t in ts:
        match t:
            case TList(TInt()) | TPair(TInt(), _, _):
                continue
            case TPair(TList(TStr()), _, _) | TFun((), TStr()):
                break
            case _:
                out.append(inner(t))
    return out


def params(t: Ty) -> str:
    match t:
        case TFun((TInt(), *more), _) | TFun((_, TInt(), *more), _):
            return f"int first {len(more)} {more}"
        case (TFun((x,), _) | TPair(x, _, _)) | TList(TFun((x, _), _)):
            return f"one {x}"
        case _:
            return "none"


def ends(ts: tuple[Ty, ...]) -> str:
    match ts:
        case ():
            return "empty"
        case (x, *_, y) | (x as y,):
            return f"{x} {y}"
        case _:
            return "none"


def main() -> None:
    i, s = TInt(), TStr()
    li, ls = TList(i), TList(s)
    f = TFun((i, s), i)
    ts: list[Ty] = [i, s, li, ls, f, TFun((), s), TList(li), TFun((), ls), TPair(i, ls, 0), TPair(li, s, 2), TPair(s, li, 3),
                    TPair(li, li, 1), TPair(s, f, 1), TPair(ls, f, 0), TPair(ls, f, 9), TList(f), TFun((), f), TPair(s, s, 7)]
    print([ints(t) for t in ts])
    for t in ts:
        print(inner(t), captured_last(t))
    print(loop(ts), loop([li, i, s]), loop([i, TFun((), s), s]))
    for sh in [Dot("d", (0, 4), []), Shape("s", (0, 4), [1, 2, 3]), Shape("s", (5, 0), []), Shape("any", (1, 2), []),
               Shape("s", (1, 1), [9]), Shape("s", (1, 1), [])]:
        print(shapes(sh))
    print(shapes(None))
    more: list[Ty] = [TFun((s, i, s), s), TFun((s,), s), TList(TFun((s, s), i))]
    for t in ts + more:
        print(params(t))
    print(ends(()), ends((s,)), ends((s, i, li)))
    for d in [{"a": [1, 2]}, {"b": [1, 2]}, {"a": [1], "b": [7], "c": [3]}, {"a": [6]}, {"d": [4, 5, 6]}, {"e": [1]}]:
        print(table(d))
    print([[both(a, b) for b in ts[2:9]] for a in ts[2:9]])
    print([[two(a, b) for b in ts[:8]] for a in ts[:8]])


if __name__ == "__main__":
    main()
