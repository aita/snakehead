# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What the flow of types follows since argparse and copy, generators, exceptions, operators' methods and what a library calls: each
# value here reaches its place in a way that a rule could forget (docs/design/flow-types.md, 9).
import copy
import functools
import operator


class Num:
    def __init__(self, n):
        self.n = n
        self.met = None

    def __add__(self, o):
        self.met = o
        if isinstance(o, Num):
            return Num(self.n)
        return NotImplemented

    def __radd__(self, o):
        self.met = o
        return Num(self.n)

    def __eq__(self, o):
        # (what the runtime compares: `o` came here through `in`, a dict's key, a list's index)
        self.met = o
        return isinstance(o, Num) and self.n == o.n

    def __hash__(self):
        return 5

    def __lt__(self, o):
        return other_way(o, self)


def other_way(a, b):
    a.met = b.n
    made = type(a)(str(b.n))   # (an object of a class that is known here only by its object)
    return made.n > str(a.n)


class Told(Num):
    def __iadd__(self, o):
        self.met = o
        return 1.5 if o == 2 else self


def show(*xs):
    print(" ".join([type(x).__name__ for x in xs]))


def operators():
    a, b = Num(1), Num(2)
    c = a + b
    show(a.met, c, c.met)
    c = 3 + a
    show(a.met, c)
    c = b.__radd__("s")
    show(b.met, c)
    r = a.__add__(4)
    show(a.met, r)
    show(sum([a, b], a), a.met, b.met)
    show(functools.reduce(operator.add, [a, b, a]), a.met)
    print(b in [a, Num(2)], {a: 1}.get(b), [a, b].index(Num(2)))
    show(a.met, b.met)
    print([q.n for q in sorted([Num(3), Num(1), Num(2)])])
    t = Told(7)
    t += 1
    show(t, t.met)
    t += 2
    show(t)
    xs = [1]
    try:
        xs += Num(4)
    except TypeError as e:
        print(e)
    show(xs)
    for q in (Told(1), 2, "x"):
        w = q
        w += "y" if q == "x" else 1
        show(w)


def numbers(n):
    k = 0
    while k < n:
        got = yield k
        if got is not None:
            yield got
        k += 1
    return "end"


def around(n):
    end = yield from numbers(n)
    yield end


def lists():
    for q in ([1], [2]):
        yield q


class Bag:
    def __init__(self, xs):
        self.xs = xs

    def __iter__(self):
        for q in self.xs:
            yield q


class Turns:
    def __init__(self):
        self.k = 0

    def __iter__(self):
        return self

    def __next__(self):
        self.k += 1
        if self.k > 3:
            raise StopIteration("done")
        return self.k if self.k < 3 else "three"


def generators():
    g = numbers(3)
    first = next(g)
    sent = g.send("sent")
    show(first, sent, next(g))
    print(list(around(2)))
    for q in lists():
        held = q
        held.append("s")
        show(held[0], held[-1])
    for q in list(Bag([[1], [2]])):
        q.append(None)
        show(q[-1])
    for q in Turns():
        last = q
    show(last, next(iter(Turns())), next(iter([]), None))
    print(",".join(Bag(["a", "b"])), any(Bag([0, 1])), sorted(Bag([2, 1])), dict(enumerate(Bag("xy"))))
    any_of = [Bag([2.5]), [1], "s"]
    for b in any_of:
        for q in b:
            x = q
            show(x)
    a, b = Bag([1, "two"])
    show(a, b)
    star, *rest = Bag([1.5, 2, "three"])
    show(star, rest[0], rest[1])


class Known(Exception):
    def __init__(self, what):
        self.what = what


class Below(Known):
    pass


class Low(ValueError):
    pass


def fail(e):
    raise e


def throwing():
    try:
        yield 1
    except Known as e:
        kept = e
        yield kept.what


def text(e):
    return str(e) + "!"


def exceptions():
    for e in (Known("s"), Below(2), Low("low"), KeyError("k"), FileNotFoundError(2, "none")):
        try:
            fail(e)
        except Known as k:
            caught = k
            show(caught, caught.what)
        except (ValueError, LookupError) as v:
            caught = v
            show(caught)
            print(text(caught), isinstance(caught, Low))
        except OSError as o:
            show(o)
            print(o.errno)
    try:
        raise Below(None)
    except TypeError as e:
        show(e)
    except Known as e:
        show(e.what)
    g = throwing()
    next(g)
    show(g.throw(Known(2.5)))
    try:
        fail(Below([1]))
    except Exception as e:
        kept = e
    kept.what.append("s")
    show(kept.what[-1])


class Part:
    def __init__(self, xs):
        self.xs = xs
        self.own = None


def copies():
    p = Part([1])
    q = copy.deepcopy(p)
    q.xs.append("s")
    q.own = 1.5
    show(q, q.xs[-1], p.xs[-1], p.own)
    r = copy.copy(p)
    r.xs.append(None)
    show(p.xs[-1], r.xs[0])
    r.xs = "other"
    show(p.xs, r.xs)
    show(copy.copy(3), copy.deepcopy((1, "a"))[1], copy.copy({"k": p})["k"].xs)


def until(n):
    while True:
        for i in range(3):
            if i == n:
                return n
        else:
            break   # (it leaves the outer loop: the result may be None)


def buffers():
    b = bytearray(b"abc")
    show(b[0], b[0:1], b + b"d", b"d" + b, b.decode(), b * 2, bytes(b).split(b"b")[0])
    b += b"x"
    show(until(1), until(5))
    print(b, 98 in b, [q for q in b][-1], b.pop())


operators()
generators()
exceptions()
copies()
buffers()
