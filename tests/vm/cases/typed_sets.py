# SPDX-License-Identifier: MIT
# Typed sets (set[T]) in the VM: each one a set of dynamic code holding its elements as Anys.
# s op= t changes s in place; elements come out through sorted().


class C:
    def __init__(self) -> None:
        self.s: set[int] = {1}


def evens(xs: list[int]) -> set[int]:
    out: set[int] = set()
    for x in xs:
        if x % 2 == 0:
            out.add(x)
    return out


def main() -> None:
    s: set[int] = {3, 1, 2}
    a = s
    s |= {3, 4}
    s &= {1, 3, 4}
    s ^= {9}
    s -= {1}
    print(sorted(s), sorted(a), len(s))
    t: set[str] = {"a", "b"}
    u = t
    t |= {"c"}
    t -= {"a"}
    print(sorted(t), sorted(u), "b" in t, "a" not in t)
    v: set[int] = {1, 2}
    v ^= v
    print(sorted(v), len(v), bool(v), bool(s))
    c = C()
    al = c.s
    c.s |= {2}
    print(sorted(al))
    ls: list[set[int]] = [{1}, {2}]
    ls[0] |= {7}
    print(sorted(ls[0]), len(ls))
    e = evens([1, 2, 3, 4, 4, 6])
    print(sorted(e), 4 in e, 5 in e)
    e.discard(4)
    e.remove(2)
    print(sorted(e), e == {6}, e != {6}, sorted({1, 2} | {3}), sorted({1, 2} & {2}), sorted({1, 2} - {2}),
          sorted({1, 2} ^ {2, 3}))
    w = set([5, 5, 6])
    print(sorted(w), 5 in w)
    try:
        e.remove(42)
    except KeyError as k:
        print("KeyError", k)
    fl: set[float] = {0.5, 1.5}
    print(sorted(fl), 0.5 in fl)


if __name__ == "__main__":
    main()
