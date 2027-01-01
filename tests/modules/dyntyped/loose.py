# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dynamic code given objects of typed classes."""
from typing import Any


def use(cm: Any, fail: Any) -> None:
    with cm as c:
        print("in", c.n)
        if fail:
            raise ValueError("no")
    print("after")


def make(cls: Any) -> Any:
    return cls("x", [1], ks=["b"]), cls(name="y", n=4, xs=[], ks=["c"])


def show(x: Any) -> None:
    print(x)


def reads(o: Any) -> None:
    xs = o.xs
    print(xs, len(xs), xs[0], xs[-1], xs[1:], xs + [9], xs == [3, 1, 2], [9] + xs, xs * 2, 3 in xs, xs.index(1), xs.count(2), sorted(xs), max(xs))
    print(xs is o.xs, xs is o.ys, id(xs) == id(o.xs), xs == o.ys, type(xs) is list, isinstance(xs, list), str(xs), repr(xs), f"{xs}")
    for x in xs:
        print(x, end=" ")
    a, *b = xs
    print(a, b, list(xs), tuple(xs), [x + 1 for x in xs], ",".join(o.ss), dict(o.ps), o.ps, xs.copy(), {1: xs})
    ys = list(xs)
    ys.append(7)
    zs = xs.copy()
    zs.append(8)
    print(ys, zs, o.xs)
    o.xs = o.xs + [4]
    o.ys = ys
    print(o.xs, o.ys)
    t = [xs, xs]
    print(t, xs < [4], [1] < xs, bool(xs), not xs)


# (the changes of a field's typed list: refusals.py)
def append(b: Any) -> None:
    b.xs.append(1)


def bound(b: Any) -> None:
    f = b.xs.append
    f(1)


def item(b: Any) -> None:
    b.xs[0] = 5


def items(b: Any) -> None:
    b.xs[0:1] = [4]


def delete(b: Any) -> None:
    del b.xs[0]


def delete_slice(b: Any) -> None:
    del b.xs[0:1]


def add(b: Any) -> None:
    b.xs += [4]


def held(b: Any) -> None:
    xs = b.xs
    xs += [4]


def sort(b: Any) -> None:
    b.xs.sort()


def sort_key(b: Any) -> None:
    b.xs.sort(key=lambda x: -x)


def assign(b: Any) -> None:
    b.xs = b.xs + [9]


def tries(make_box: Any) -> None:
    for f in (
        append,
        bound,
        item,
        items,
        delete,
        delete_slice,
        add,
        held,
        sort,
        sort_key,
    ):
        b = make_box([3, 2])
        xs = b.xs
        f(b)
        print(b.xs, xs is b.xs, len(xs))
    b = make_box([3, 2])
    assign(b)
    print(b.xs, b.xs is b.xs)


def append_str(b: Any) -> None:
    b.xs.append("s")


def item_none(b: Any) -> None:
    b.xs[0] = None


def items_str(b: Any) -> None:
    b.xs[0:1] = [4, "s"]


def add_float(b: Any) -> None:
    b.xs += [1.5]


def insert_list(b: Any) -> None:
    b.xs.insert(0, [1])


def append_pair(b: Any) -> None:
    b.pairs.append(("a", 2))


def append_nested(b: Any) -> None:
    b.rows[0].append("s")


def append_row(b: Any) -> None:
    b.rows.append(["s"])


def refused(make_box: Any) -> None:
    n = 0
    for f in (append_str, item_none, items_str, add_float, insert_list, append_pair, append_nested, append_row):
        b = make_box([3, 2])
        try:
            f(b)
        except TypeError as e:
            n += 1
            print(e)
            print(b.xs, b.pairs, b.rows)
    print(n)
