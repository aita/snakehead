# snakehead: mode=python
# expect: the class Adder, defined in a function, is made a second time, with other values: not supported by Snakehead yet (define it in the module)
# expect-line: 26
"""A class statement of a function that makes another class in its second run is an error there: never the first class with new values."""


def body():
    class C:
        xs = []

    C.xs.append(1)
    return C.xs


def stored():
    class C:
        n = 0

    C.n += 1
    return C.n


def counter(k):
    n = k

    class Adder:
        def add(self):
            nonlocal n
            n += 1
            return n

    return Adder


def kept(n):
    class Kept:
        def m(self):
            return n

    return Kept()


for f in (body, stored):
    print(f())
    try:
        f()
    except TypeError as e:
        print(e)
    else:
        raise SystemExit("made")
a = counter(1)()
print(a.add(), a.add())
try:
    kept(1)
    type(kept(2))()
except TypeError as e:
    print(e)
print(counter(1)().add())
