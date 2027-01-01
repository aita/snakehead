# snakehead: mode=python
# Tuples as the keys of dicts and sets: of plain values, nested, of numbers that are equal across their types, of
# objects with an __eq__ of their own; and loops over items() that take the pair apart.
from typing import Any


class Loud:
    def __init__(self, n: int, log: list[str]) -> None:
        self.n = n
        self.log = log

    def __hash__(self) -> int:
        self.log.append(f"hash {self.n}")
        return 7

    def __eq__(self, other: object) -> bool:
        self.log.append(f"eq {self.n}")
        return isinstance(other, Loud) and other.n == self.n


def plain() -> None:
    s = {(i, i * 7) for i in range(100)}
    print(sum(1 for i in range(200) if (i, i * 7) in s), (3, 22) in s, (3, 21) not in s, (-1, -2) in s)
    d = {(x, str(y)): x * y for x in range(-3, 4) for y in range(3)}
    print(d, d[(-1, "2")], d.get((9, "0")), d.get((-3, "1"), 5), d.get((9, "1"), 5))
    d[(-1, "2")] = 100
    d[(2**70, "big")] = 1
    d[(2**70, "big")] += 1
    d[(-(2**47), "edge")] = 3
    print(d[(-1, "2")], d[(2**70, "big")], d.get((-(2**47), "edge")), d.get((2**47, "edge")), len(d))
    deep: dict[Any, int] = {((1, 2), (3, ("a", None))): 1, ((1, 2), (3, ("b", None))): 2}
    print(deep[((1, 2), (3, ("b", None)))], ((1, 2), (3, ("c", None))) in deep)
    deeper: dict[Any, str] = {((((((1,),),),),),): "x"}
    print(deeper[((((((1,),),),),),)], ((((((2,),),),),),) in deeper)
    order = {(3, 1.5), (1, 2.5), (2, 0.0), (0, -0.0), (5, 1e300)}
    print([x for x in order], (2, -0.0) in order)
    try:
        print(d[(77, "none")])
    except KeyError as e:
        print("KeyError", e)


def mixed() -> None:
    nan = float("nan")
    d: dict[Any, Any] = {(1, 2): "ints", (nan, 1): "nan", (None, True): "none", ("a", 1.0): "str"}
    print(d.get((1.0, 2)), d.get((True, 2.0)), d.get((nan, 1)), d.get((None, 1)), d.get(("a", True)), d.get((1, 2, 3)), d.get(()))
    d[(1.0, 2.0)] = "changed"
    print(d, len(d))
    s: set[Any] = {(1, 2), 1.0, (1, (2, 3))}
    print((True, 2) in s, 1 in s, True in s, (1, (2.0, 3)) in s, "1" in s, None in s)
    s.add((1.0, 2.0))
    s.add((1, 2, 3))
    s.discard((1, 2))
    print(len(s), (1, 2) in s)
    for bad in ([1], ([1], 2)):
        try:
            print(bad in s)
        except TypeError as e:
            print("TypeError", e)


def loud() -> None:
    log: list[str] = []
    a, b, c = Loud(1, log), Loud(2, log), Loud(1, log)
    d: dict[Any, int] = {(1, a): 1, (1, b): 2}
    print(d.get((1, c)), d.get((1, a)), (1, c) in d, log)
    log.clear()
    s: set[Any] = {(1, a), (2, b)}
    print((1, c) in s, (2, c) in s, log)


def pairs() -> None:
    d = {i: i * i for i in range(12)}
    total = 0
    k = v = 0
    for k, v in d.items():
        if k == 3:
            continue
        if k == 9:
            break
        total += k * v
    else:
        print("no break")
    print(total, k, v)
    for k, v in d.items():
        d[k] = v + 1
    print(d)
    texts = {"a": 1.5, "b": -0.5}
    print([(k, v) for k, v in texts.items()], {v: k for k, v in texts.items()})
    for t in texts.items():
        x, y = t
        print(t, x, y)
    nested = {(1, 2): {"x": [1]}, (3, 4): {"y": [2, 3]}}
    for (p, q), inner in nested.items():
        for name, xs in inner.items():
            print(p, q, name, xs)
    try:
        for k, v in d.items():
            if k == 5:
                del d[k]
    except RuntimeError as e:
        print(e, k, v)
    try:
        for k, v in d.items():
            if k < 100:
                del d[k]
                d[k + 100] = v
    except RuntimeError as e:
        print(e, len(d))
    it = iter(d.items())
    first = next(it)
    print(first, len(list(it)))
    mixed: dict[Any, Any] = {1: "a", "b": 2.5, None: [1]}
    for key, value in mixed.items():
        print(key, value)


plain()
mixed()
loud()
pairs()
