# snakehead: mode=python
"""A function that some calls give an int and others a str: a copy for each type that a call's argument has."""
import functools
import traceback


def size(x, k):
    t = 0
    for i in range(k):
        if isinstance(x, int):
            t += x & i
        else:
            t += len(x) + i
    return t


def poly(x, n=3):
    t = 0
    for i in range(n):
        t = t * 0.5 + x * x - i
    return t


# a call that may give either keeps the function as it is written, and so does one of None or of an object
class Node:
    def __init__(self, v):
        self.v = v


def kind(x):
    if x is None:
        return "nothing"
    if isinstance(x, bool):
        return f"bool {x}"
    if isinstance(x, (int, float)):
        return f"number {x + 1}"
    if isinstance(x, Node):
        return "node " + kind(x.v)
    return "text " + x.upper()


# a call in a copy: the copy's own type is passed on
def outer(x, n):
    if n == 0:
        return kind(x)
    return outer(x, n - 1) + "."


# recursion over a list and what is in it
def flat(x):
    if isinstance(x, list):
        t = 0
        for y in x:
            t += flat(y)
        return t
    return x


# a name that only the branch of another type binds is no name of the module
only = "the module's"


def binds(x):
    if isinstance(x, str):
        only = x
    try:
        return only
    except UnboundLocalError:
        return "unbound"


# the parameter is another object after an assignment
def assigns(x):
    if isinstance(x, int):
        x = str(x)
    return x + "!"


# a default of another type
def named(x="none", sep="-"):
    if isinstance(x, int):
        return sep * x
    return x + sep


# defaults that are one object for every call
def gathers(x, into=[]):
    if isinstance(x, int):
        into.append(x)
    else:
        into.append(len(x))
    return into


# a function that is a value, has an attribute, is bound twice, is decorated, has a function in it
def as_value(x):
    return isinstance(x, int)


def counted(x):
    counted.calls += 1
    return x if isinstance(x, int) else len(x)


counted.calls = 0


def twice(x):
    return x if isinstance(x, int) else x + x


first = twice(4), twice("ab")


def twice(x):
    return x if isinstance(x, int) else x * 3


@functools.cache
def cached(x):
    print("computed", x)
    return x + 1 if isinstance(x, int) else x + "1"


def closes(x):
    def inner(y):
        return x + y if isinstance(x, int) else x + str(y)
    return inner


def yields(x):
    if isinstance(x, int):
        yield x
    else:
        yield from x


total = 0


def adds(x):
    global total
    total += x if isinstance(x, int) else len(x)
    return total


# methods, static and of the object
class Box:
    def __init__(self):
        self.n = 0

    def put(self, x):
        self.n += x if isinstance(x, int) else len(x)
        return self

    @staticmethod
    def shown(x):
        return x + 1 if isinstance(x, int) else x + "+"


# keyword arguments, two parameters
def pair(a, b, *, last=0):
    if isinstance(a, int) and isinstance(b, int):
        return a * b + last
    return f"{a}/{b}/{last}"


# errors: the function's own name and lines
def fails(x):
    if isinstance(x, int):
        return 1 // x
    return int(x)


def deep(x):
    if isinstance(x, int):
        return deep(x + 1 - 1)
    return deep(x)


def main():
    print(size(7, 5), size("abc", 4), size(-1, 3))
    print(poly(3), poly(0.5), poly(2, 1), poly(True))
    mixed = [1, "a", 2.5, None, True, Node(3), Node("b")]
    print([kind(x) for x in mixed])
    print(kind(1), kind("a"), kind(2.5), kind(None), kind(False), kind(Node("c")))
    print(outer(1, 2), outer("a", 3), outer(True, 1), [outer(x, 1) for x in mixed])
    print(flat([1, [2, 3], [[4]]]), flat(5))
    print(binds("s"), binds(1))
    print(assigns(1), assigns("a"))
    print(named(3), named("a"), named(), named(sep="+"), named(2, "ab"), named(x=1))
    print(gathers(1), gathers("abc"), gathers(5))
    f = as_value
    print(f(1), as_value("a"), f is as_value, f.__name__)
    print(counted(1), counted("abc"), counted.calls)
    print(first, twice(4), twice("ab"))
    print(cached(1), cached("1"), cached(1), cached("1"))
    print(closes(1)(2), closes("a")(2))
    print(list(yields(1)), list(yields([1, 2])))
    print(adds(1), adds("abc"), total)
    b = Box()
    print(b.put(1).put("abc").n, Box.shown(1), Box.shown("a"), b.shown(2))
    print(pair(2, 3), pair("a", 3), pair(2, "b", last=1), pair(b=2, a="c"), pair(2, 3, last=4))
    for x in range(2):
        try:
            print(fails(x) if x else fails(0))
        except ZeroDivisionError as e:
            print(type(e).__name__, e, [(s.name, s.lineno) for s in traceback.extract_tb(e.__traceback__)])
    try:
        fails("x")
    except ValueError as e:
        print(e, [(s.name, s.lineno) for s in traceback.extract_tb(e.__traceback__)])
    try:
        deep(1)
    except RecursionError as e:
        print(type(e).__name__)
    try:
        deep("a")
    except RecursionError as e:
        print(type(e).__name__)


main()
