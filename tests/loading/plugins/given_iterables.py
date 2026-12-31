# SPDX-License-Identifier: MIT
"""What it gives to parameters of Iterable, Sequence, Mapping and Iterator (../given_api.py)."""
import given_api as api


def nums(n):
    for i in range(n):
        yield i


class Items:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return iter(range(self.n))


class Steps:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return self

    def __next__(self):
        if self.n == 0:
            raise StopIteration
        self.n -= 1
        return self.n


def forever():
    n = 7
    while True:
        yield n
        n += 1


def attempt(name, f):
    try:
        print(name, f())
    except TypeError as e:
        print(name, "TypeError", e)


class Mine(api.Sink):
    def write_all(self, xs):
        xs = list(xs)
        print("mine", xs)
        return 100 + super().write_all(xs)

    def pick(self, xs):
        return xs[-1]


def below():
    api.use(api.Sink())
    api.use(Mine())
    print(Mine().write_all(("q",)))


def main():
    for f in [api.twice, api.once]:
        attempt("list", lambda: f([1, 2]))
        attempt("tuple", lambda: f((1, 2)))
        attempt("gen", lambda: f(nums(3)))
        attempt("set", lambda: f({1, 2}))
        attempt("range", lambda: f(range(4)))
        attempt("dict", lambda: f({1: 2}))
        attempt("items", lambda: f(Items(4)))
        attempt("steps", lambda: f(Steps(4)))
        attempt("map", lambda: f(map(int, ["5", "6"])))
        attempt("iter", lambda: f(iter([1, 2])))
        attempt("values", lambda: f({"a": 4}.values()))
        attempt("by name", lambda: f(xs=(1, 2)))
        attempt("int", lambda: f(5))
    attempt("last", lambda: api.last([1, 2]))
    attempt("last", lambda: api.last((1, 2)))
    attempt("last", lambda: api.last(range(5)))
    attempt("keys", lambda: api.keys({"a": 1}))
    k = api.K()
    attempt("m", lambda: k.m(["a", "b"]))
    attempt("m", lambda: k.m(("a", "b"), sep="+"))
    attempt("m", lambda: k.m(x for x in "abc"))
    attempt("m", lambda: k.m({"q": 1}))
    b = api.Below()
    attempt("m", lambda: b.m(("a", "b"), sep="+"))
    attempt("m", lambda: b.m(x for x in "abc"))
    g = b.m
    attempt("bound", lambda: g({"x"}))
    attempt("both", lambda: k.both((1, 2), ["a"]))
    attempt("both", lambda: k.both([1, 2], ("a", "b")))
    attempt("both", lambda: k.both(range(3), (x for x in "pq")))
    attempt("both", lambda: k.both(b={"z": 1}, a=(1,)))
    attempt("opt", lambda: api.opt())
    attempt("opt", lambda: api.opt(None))
    attempt("opt", lambda: api.opt((1, 2)))
    attempt("opt", lambda: api.opt(nums(3)))
    attempt("first", lambda: api.first(forever()))
    attempt("pairs", lambda: api.pairs({"a": 1, "b": 2}.items()))
    attempt("pairs", lambda: api.pairs(zip("ab", [3, 4])))
    attempt("pairs", lambda: api.pairs((("a", 5),)))
    for f in (lambda: api.scaled(nums(3)), lambda: api.scaled([1, 2]), lambda: api.scaled(iter((5, 6))), lambda: api.scaled(api.generated(4)), lambda: api.scaled(["a"]),
              lambda: api.scaled(5), lambda: api.scaled(map(int, "123"))):
        try:
            print(f())
        except TypeError:
            print("TypeError")
    meter = api.Meter()
    meter.feed([1.5, 2])
    meter.feed(x / 2 for x in range(3))
    print(meter.n)
    below()
    print(api.head([3, 4]), api.head(["a"]), api.head(xs=[5]), api.pair(1, "b"))
    f = api.head
    print(f([1.5]), f is api.head, f.__name__)
    print(api.apply(lambda x: x * 2, [1, "b"]))
