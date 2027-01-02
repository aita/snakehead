# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""`yield from` a value of dynamic code: what is sent, thrown and closed reaches the inner one, and its result comes back."""


def gen():
    got = []
    try:
        while len(got) < 5:
            try:
                got.append((yield len(got)))
            except KeyError as e:
                got.append(repr(e))
    finally:
        print("closed", got)
    return got


def outer(g):
    r = yield from g
    print("r", r)
    yield r


def drop(g):
    yield from g


def use(g, *vs):
    out = []
    try:
        out.append(next(g))
        for v in vs:
            out.append(g.throw(v) if isinstance(v, BaseException) else g.send(v))
    except BaseException as e:
        out.append(type(e).__name__)
        out.append(repr(e.__context__))
    g.close()
    return out


class It:
    def __init__(self):
        self.n = 0

    def __iter__(self):
        return self

    def __next__(self):
        self.n += 1
        if self.n > 3:
            raise StopIteration("res", 1)
        return self.n


class It2(It):
    def send(self, v):
        return ["sent", v]

    def throw(self, e):
        return ["thrown", repr(e)]

    def close(self):
        print("It2 closed")


for f in (outer, drop):
    print(use(f(gen()), "a", None, KeyError("k"), 3, 4, 5, 6))
    print(use(f(gen()), "a", ValueError("k"), 3))
    print(use(f([1, 2, 3]), None, "x"))
    print(use(f([1, 2, 3]), None, IndexError(1)))
    print(use(f([1, 2]), None, None, None))
    print(use(f({"a": 1}), None))
    print(use(f(5)))
    g = f(gen())
    next(g)
    print(g.close())
    print(list(g))
for c in (It, It2):
    print(use(outer(c()), None, None, None))
    print(use(outer(c()), 1, KeyError(2)))
    g = drop(c())
    next(g)
    g.close()


def flat(x):
    if isinstance(x, (list, tuple)):
        for y in x:
            yield from flat(y)
    else:
        yield x


def two(x):
    a = yield from flat(x)
    b = yield from x
    return a, b


def three(x):
    print((yield from two(x)))


print(list(flat([1, [2, (3, "a"), []], [[None]]])))
print(list(three([1, [2]])))


def catches(x):
    try:
        yield from x
    except ValueError as e:
        yield "caught", str(e), repr(e.__context__)


def bad():
    yield 1
    try:
        int("z")
    except ValueError:
        raise ValueError("mine")


print(list(catches(bad())))
