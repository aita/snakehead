# snakehead: mode=python
# `for` over values of unknown type: lists read live, sets and dicts that change size, iterators, errors
import gc


def shown(xs):
    out = []
    try:
        for x in xs:
            out.append(x)
    except (TypeError, RuntimeError, ValueError) as e:
        out.append(type(e).__name__ + ": " + str(e))
    return out


def counted():
    try:
        yield 1
        yield "two"
        raise ValueError("three")
    finally:
        print("closed")


class Letters:
    def __iter__(self):
        return iter("xyz")


class Places:
    def __getitem__(self, i):
        if i > 2:
            raise IndexError
        return i * i


class Bad:
    def __iter__(self):
        raise ValueError("no iterator")


class Down:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return self

    def __next__(self):
        if self.n == 0:
            raise StopIteration
        self.n -= 1
        return self.n


held = iter([1, 2, 3])
next(held)
for v in [[1, "a", None], (1, 2.5), (), [], {7}, frozenset([1]), {1: 2}, {1: 2}.items(), {"k": 0}.values(), "abc", b"ab",
          range(3), counted(), held, held, Letters(), Places(), Bad(), Down(3), None, 5, map(str, [1, 2]), range(5, 0, -2), range(0),
          range(-2**63, 2**63 - 1, 2**62)]:
    print(shown(v))


def growing(xs, most):
    n = 0
    for x in xs:
        n += 1
        if n < most:
            xs.append(x)
    return n, len(xs)


def shrinking(xs):
    seen = []
    for x in xs:
        seen.append(x)
        xs.pop()
    return seen


print(growing([1, "b"], 10), shrinking([1, 2, "c", 4, 5]))


def changing(s, new):
    seen = 0
    try:
        for x in s:
            seen += 1
            if new:
                s.add("new")
            else:
                s.discard(x)
    except RuntimeError as e:
        return seen, str(e)
    return seen, len(s)


print(changing({1, 2, 3}, True), changing({1, 2, 3}, False), changing({1}, False), changing({"new"}, True))


def swapped(s):   # (the size is what counts, as in CPython)
    seen = []
    for x in s:
        seen.append(x)
        if x == 1:
            s.discard(2)
            s.add(3)
    return seen


print(swapped({1, 2}))


def rebound(xs):   # the loop keeps the list it began with, also through collections
    n = 0
    for x in xs:
        xs = None
        gc.collect()
        n += len(x)
    else:
        n += 100
    return n


print(rebound([[1] * i for i in range(4)] + ["ab"]), rebound(("a", [1, 2])), rebound({"a", "bc"}))


def pairs(xs, stop):
    for i, (a, b) in enumerate(xs):
        for c in b:
            if c == stop:
                return i, a, c
            if c == "skip":
                break
        else:
            continue
        print("left", i)
    return None


print(pairs([(1, "ab"), (2, ["skip", 9]), (3, (4, 5))], 5), pairs([(1, {2})], 3))


def walked(xs):
    for x in xs:
        if x:
            yield x
        for y in xs:
            if y == x:
                yield y, x


print(list(walked([0, 1, "a"])), sorted(walked({1, 2}), key=str))


# loops inside a generator: the ones that yield, the ones that do not, and what they walk through collections
def summed(groups):
    for g in groups:
        n = 0
        for x in g:
            n += len([x])
            gc.collect()
        yield n
        kept = [str(x) for x in g]
        for y in kept:
            if y == "2":
                break
        else:
            yield kept
    for g in groups:
        for x in g:
            pass


print(list(summed([[1, "a"], (1, 2), {3}, range(3), "xy", {"k": 1}, iter([1, 2, 3])])))


def fresh(k):   # (what the loop walks has no other name)
    for x in ([str(k)] * 3 if k else (k, k)):
        gc.collect()
        [[] for _ in range(50)]
        k = x
    yield k
    for x in frozenset([str(k) + "z"]):
        gc.collect()
        yield x


print(list(fresh(7)), list(fresh(0)))
