# snakehead: mode=python
"""Attributes of a module's functions."""


def bench(n):
    if bench.data is None:
        bench.data = list(range(n))
    bench.runs += 1
    return sum(bench.data), bench.runs


bench.data = None
bench.runs = 0
print(bench(3), bench(9))


def fib(n):
    """With its results kept."""
    if n in fib.cache:
        return fib.cache[n]
    fib.cache[n] = r = n if n < 2 else fib(n - 1) + fib(n - 2)
    return r


print(hasattr(fib, "cache"), getattr(fib, "cache", "none"))
try:
    fib(3)
except AttributeError as e:
    print(e)
fib.cache = {}
print(fib(30), len(fib.cache), hasattr(fib, "cache"), getattr(fib, "cache")[5])


def count():
    count.n += 1
    return count.n


try:
    count()
except AttributeError as e:
    print(e)


def outer():
    def start(at):
        count.n, count.of = at, "outer"

    start(4)
    return count()


count.of = None
print(outer(), count(), count.of, count.n)


def shadowed(count):
    return count.n


class Has:
    n = "its own"


print(shadowed(Has()), [count() for _ in range(3)])
for count.n in (10, 20):
    print(count())


# a name that a function binds itself is not the module's function
def counted():
    return 0


counted.data = 1


def by_import():
    from math import floor as counted

    return counted(2.5), hasattr(counted, "data")


def by_class():
    class counted:
        data = "the class's"

    return counted.data


print(counted.data, by_import(), by_class(), counted.data)
