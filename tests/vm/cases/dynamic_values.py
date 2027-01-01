# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What CPython's library code does with values: `:=`, `is` between Anys, built-in types and
# methods as values, type(x), isinstance with types known when it runs, map and filter, generator
# expressions as values, objects with __iter__ and __next__, `yield from` any iterable, f"{x=}",
# and `with` on a manager known when it runs.
_missing = object()


class Countdown:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return self

    def __next__(self):
        if self.n == 0:
            raise StopIteration
        self.n -= 1
        return self.n


class Bag:
    def __init__(self, *items):
        self.items = list(items)

    def __iter__(self):
        return iter(self.items)


class Swallow:
    def __init__(self, kinds):
        self.kinds = kinds
        self.seen = None

    def __enter__(self):
        print("enter")
        return self

    def __exit__(self, kind, e, tb):
        self.seen = e
        print("exit", None if kind is None else kind.__name__)
        return isinstance(e, self.kinds)


def lookup(d, k, default=None):
    if (v := d.get(k, _missing)) is _missing:
        return default
    return v


def walrus():
    d = {"a": 1, "n": None}
    print(lookup(d, "a"), lookup(d, "n", 5), lookup(d, "z", 6))
    xs = [1, 2, 3, 4]
    while (n := len(xs)) > 2:
        print(n, xs.pop())
    print([y for x in xs if (y := x * 10) > 10])


def types():
    table = {int: "i", str: "s", list: "l", dict: "d", tuple: "t", float: "f", bool: "b", type(None): "n", set: "S"}
    print([table.get(type(v), "?") for v in [1, "a", [1], {}, (), 2.5, True, None, {1}, Bag()]])
    kinds = (int, str)
    print([isinstance(v, kinds) for v in [1, "a", 2.0, True, None]], isinstance([], list), isinstance(Bag(), Bag))
    for t in [int, str, list, tuple, dict, float, bool]:
        print(t.__name__, t(), end=" ")
    print()
    t = int
    print(t("12") + 1, list(map(str, [1, 2.5, None])), type(3) is t, type(Bag()) is Bag, type(Bag()).__name__)
    a = [1]
    b = a
    print(a is b, a is [1], a is not b, None is None, callable(len), callable(a), callable(Bag), callable(a.append))


def methods():
    xs = []
    add = xs.append
    add(3)
    add(1)
    xs.sort()
    print(xs, hasattr(xs, "append"), hasattr(xs, "nope"), hasattr({}, "keys"), hasattr("s", "keys"))
    step = iter(xs).__next__
    print(step(), step())
    try:
        step()
    except StopIteration:
        print("stop")
    print(xs.__len__(), xs.__contains__(3), xs.__getitem__(0))
    upper = "ab".upper
    print(upper(), sorted([2, 1, 3], key={1: 9, 2: 8, 3: 7}.get))


def gen(xs):
    yield from xs
    yield from Bag(7, 8)
    yield from "ab"


def iteration():
    print(list(Countdown(3)), [x for x in Bag(1, 2)], list(gen([1])), next(Countdown(2)), next(Countdown(0), "end"))
    k = 10
    squares = (x * k for x in range(5) if x % 2)
    print(next(squares), list(squares), list(filter(None, [0, 1, "", "a"])), list(filter(lambda v: v > 1, [1, 2, 3])))
    print(list(map(lambda a, b: a + b, [1, 2, 3], [10, 20])), sum(x for x in Bag(1, 2, 3)))
    print(any(x > 2 for x in [1, 2, 3]), all(x > 2 for x in [1, 2, 3]), ",".join(str(x) for x in Bag(1, 2)))
    for i in map(str, Countdown(2)):
        print(i, end=";")
    print()


def managers(make):
    with make(ValueError) as m:
        int("x")
    print(repr(m.seen), str(m.seen))
    try:
        with make((KeyError, IndexError)):
            {}["k"]
        with make(KeyError):
            print("body")
            int("y")
    except ValueError as e:
        print("out", e)
    for i in range(3):
        with make(KeyError):
            if i == 1:
                continue
            print(i)


def main():
    walrus()
    types()
    methods()
    iteration()
    managers(Swallow)
    x = [1, "a"]
    n = 2.5
    print(f"{x=} {n + 1 = :.3f} {n=!s}")


if __name__ == "__main__":
    main()
