"""Containers in a `T | None` and in a union, narrowed by `is not None`, isinstance and match, then
read and written: a dict of int, str, bool and class keys, a set, a frozenset, a tuple of them."""

from dataclasses import dataclass


@dataclass(unsafe_hash=True)
class A:
    x: int = 0


@dataclass
class B:
    x: int = 0


def ints(d: dict[int, int] | None) -> int:
    if d is not None:
        d[5] = 6
        return d[1] + len(d)
    return -1


def strs(d: dict[str, int] | int) -> int:
    if isinstance(d, dict):
        return d["a"] + sum(d.values())
    return d


def objects(d: dict[str, A] | A | None) -> int:
    match d:
        case A(x=x):
            return x
        case dict():
            return d["a"].x
        case None:
            return 0


def first(d: dict[int, A] | None) -> A:
    if d is None:
        return A(0)
    for k, v in d.items():
        if k > 1:
            return v
    return d[1]


def by_class(d: dict[A, int] | B | int) -> int:
    if isinstance(d, dict):
        return d[A(1)]
    if isinstance(d, B):
        return -d.x
    return d


def two(d: dict[bool, int] | None, e: dict[A, int] | None) -> bool:
    if d is None:
        return False
    return d[True] == 1 and e == {A(1): 2}


def grown(s: set[int] | None) -> int:
    if s is not None:
        s.add(7)
        return len(s) + (1 if 7 in s else 0)
    return -1


def set_or_int(s: set[int] | int) -> int:
    if isinstance(s, set):
        return len(s)
    return s


def frozen(s: frozenset[str] | None) -> bool:
    return s is not None and "a" in s


def frozen_or_str(s: frozenset[str] | str | None) -> int:
    if isinstance(s, frozenset):
        return len(s)
    return 0 if s is None else -1


def either_set(s: frozenset[str] | set[int] | None) -> int:
    match s:
        case frozenset():
            return len(s)
        case set():
            return -len(s)
        case None:
            return 0


def same(s: set[int] | int, t: set[int] | int) -> bool:
    return s == t


def pair(t: tuple[dict[str, int], int] | None) -> int:
    if t is None:
        return 0
    d, n = t
    return d["a"] + n


def pair_or_str(t: tuple[dict[int, int] | None, int] | str) -> int:
    if isinstance(t, tuple):
        d, n = t
        return n if d is None else d[1] + n
    return -1


def of_dicts(t: list[dict[int, int]] | int) -> int:
    if isinstance(t, list):
        return t[0][1]
    return t


def main() -> None:
    shared = {1: 2}
    print(ints(shared), ints({1: 3}), ints(None), shared)
    print(strs({"a": 1, "b": 2}), strs(5))
    print(objects({"a": A(3)}), objects(A(4)), objects(None))
    print(first({1: A(1), 2: A(2)}), first({1: A(1)}), first(None))
    print(by_class({A(1): 9}), by_class(B(3)), by_class(7))
    print(two({True: 1}, {A(1): 2}), two({True: 1}, {A(1): 3}), two(None, None))
    print(grown({1, 2}), grown(None), set_or_int({1, 2}), set_or_int(5))
    print(frozen(frozenset(["a"])), frozen(None))
    print(frozen_or_str(frozenset(["a"])), frozen_or_str("a"), frozen_or_str(None))
    print(either_set(frozenset({"a", "b"})), either_set({1}), either_set(None))
    print(same({1, 2}, {2, 1}), same({1}, {2}), same({1}, 1))
    print(
        pair(({"a": 1}, 2)),
        pair(None),
        pair_or_str(({1: 5}, 2)),
        pair_or_str((None, 3)),
        pair_or_str("x"),
    )
    print(of_dicts([{1: 8}]), of_dicts(3))


if __name__ == "__main__":
    main()
