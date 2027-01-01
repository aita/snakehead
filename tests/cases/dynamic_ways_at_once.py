# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What dynamic code does at once where it is as nearly always, and the same where it is not: calls with spread arguments, loops over
objects below list, lists made with room, short sorts, items deleted, names that nothing reads, yield from."""
import collections


def attempt(f, *args):
    try:
        print(f(*args))
    except Exception as e:
        print(type(e).__name__, e)


class Canvas(object):
    def __init__(self):
        self.seen = []

    def plot(self, x, y, r, g, b):
        self.seen.append((x, y, r, g, b))
        return len(self.seen)

    def any_number(self, *args):
        return args

    def with_default(self, x, y, z=9):
        return x, y, z


c = Canvas()
for colour in ((1, 2, 3), [4, 5, 6], range(3), "abc", {7: 1, 8: 2, 9: 3}, (1, 2), (1, 2, 3, 4), 5):
    attempt(lambda: c.plot(0, 1, *colour))
print(c.seen)
attempt(lambda: c.any_number(1, *(2, 3), *[4]))
attempt(lambda: c.with_default(1, *(2,)))
attempt(lambda: c.with_default(1, *(2, 3)))
c.plot = lambda *args: "own " + str(args)
attempt(lambda: c.plot(0, 1, *(1, 2, 3)))
c.other = 5
attempt(lambda: c.with_default(*(1, 2, 3)))


class Stack(list):
    def top(self):
        return self[-1]


class Counting(list):
    def __len__(self):
        return 7


def walk(xs):
    total = 0
    for x in xs:
        total += x
        if x == 2 and len(xs) < 6:
            xs.append(10)
    return total, len(xs), bool(xs)


print(walk(Stack([1, 2, 3])), walk(Counting([5])), walk(Stack()), Stack([4]).top())


def lists(xs, d):
    a = [x + 1 for x in xs]
    b = []
    for x in xs:
        b.append(x)
    e = []
    for x in xs:
        if x > 1:
            break
        e.append(x)
    f = [(k, v) for k, v in d.items()]
    g = []
    for x in g:
        g.append(x)
    h = [y for x in a for y in (x, x)]
    b.extend(range(20))
    a.append("end")
    return a, b, e, f, g, h


print(lists([1, 2, 3], {"a": 1}))
print(lists((), {}))


def grows(xs):
    out = [x for x in xs if not xs.append(x) or True] if len(xs) < 0 else []
    for x in xs:
        out.append(x)
        if len(xs) < 8:
            xs.append(x + 1)
    return out


print(grows([1, 2]))


def sorts():
    for n in range(0, 20):
        for r in (False, True):
            a = [("b", "a", "ab", "", "é", "zz", "a\0")[(i * 5 + n) % 7] + "x" * (i % 2) for i in range(n)]
            b = list(a)
            b.sort(reverse=r)
            if b != sorted(a, reverse=r):
                print("wrong", a)
    a = ["b", "a", "c"]
    a.sort()
    print(a)
    same = ["x" * 2, "a", "".join(["x", "x"])]
    first = same[0]
    same.sort()
    print(same, same[1] is first)


sorts()
attempt(lambda: ["b", 1, "a"].sort())


def deletes():
    d = {}
    for i in range(60):
        d[i] = i
        d[str(i)] = i
        if i % 3 == 0:
            del d[i]
        if i % 5 == 0:
            del d[str(i)]
    print(len(d), list(d)[:5], list(d)[-3:])
    for key in (0, "0", (1, 2), None, [1]):
        try:
            del d[key]
        except Exception as e:
            print(type(e).__name__, e)
    for key in list(d):
        del d[key]
    print(d)
    d["again"] = 1
    print(d)


deletes()


def unread(pairs):
    n = 0
    for i, (a, b) in enumerate(pairs):
        n += a
    x, y = n, i
    return x


attempt(unread, [(1, 2), (3, 4)])
attempt(unread, [(1, 2), (3, 4, 5)])
attempt(unread, [(1, 2), 3])


def inner(n):
    got = None
    for i in range(n):
        got = yield i
        if got:
            print("got", got)
    return "done"


class Holder(object):
    def __iter__(self):
        return inner(2)


def outer():
    r = yield from inner(2)
    yield r
    yield from Holder()
    yield from [7, 8]
    yield from "ab"


g = outer()
print(next(g), g.send("x"), list(g))

counter = collections.Counter()
for word in "a b a c b a".split():
    counter[word] += 1
counter["z"] += 0
print(counter, counter["none"], len(counter))
print([a + b for a, b in zip([1, 2, 3], (4, 5))], list(zip([1], [2, 3])))


class Item(object):
    def __init__(self, n):
        self.n = n


# is and == of the same object, of equal ones, and of what is no object
one, two = Item(1), Item(1)
t = (1, 2)
print(one is one, one is two, one == one, one == two, t is t, None is None, one is None, t is not None)
