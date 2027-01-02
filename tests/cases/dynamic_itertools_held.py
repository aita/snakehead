# snakehead: mode=python
# An iterator of dynamic code given to a function of itertools is walked as far as the function goes: what else holds it goes on there.
import functools
import heapq
import itertools
import operator


def gen(n=6):
    for i in range(n):
        yield i


def endless():
    i = 0
    while True:
        yield i
        i += 1


def show(name, h, got):
    print(name, got, next(h, "ENDED"))


def f():
    h = gen()
    for x in itertools.islice(h, 3):
        break
    show("islice break", h, x)
    h = gen()
    show("islice", h, list(itertools.islice(h, 3)))
    h = gen()
    show("islice step", h, list(itertools.islice(h, 0, 4, 2)))
    h = gen()
    show("takewhile", h, list(itertools.takewhile(lambda x: x < 2, h)))
    h = gen()
    for x in itertools.dropwhile(lambda x: x < 2, h):
        break
    show("dropwhile", h, x)
    h = gen()
    for x in itertools.pairwise(h):
        break
    show("pairwise", h, x)
    h = gen()
    for x in itertools.batched(h, 2):
        break
    show("batched", h, x)
    h = gen()
    for x in itertools.filterfalse(lambda x: x % 2 == 0, h):
        break
    show("filterfalse", h, x)
    h = gen()
    for x in itertools.cycle(h):
        break
    show("cycle", h, x)
    h = gen()
    for x in itertools.chain(h, [9]):
        break
    show("chain", h, x)
    h = gen()
    for x in itertools.chain.from_iterable([h, [9]]):
        break
    show("from_iterable", h, x)
    h = gen()
    for x in itertools.accumulate(h):
        if x == 1:
            break
    show("accumulate", h, x)
    h = gen()
    for x in itertools.zip_longest(h, [1]):
        break
    show("zip_longest", h, x)
    h = gen()
    for x in itertools.starmap(operator.add, zip(h, h)):
        break
    show("starmap", h, x)
    h = gen()
    a, b = itertools.tee(h)
    show("tee", h, (next(a), next(a), next(b)))
    h = gen()
    for k, g in itertools.groupby(h, lambda x: x // 2):
        break
    show("groupby", h, (k, list(g)))
    h = gen()
    for x in heapq.merge(h, [3]):
        break
    show("merge", h, x)
    h = gen()
    for x in zip(h, [1, 2]):
        pass
    show("zip", h, x)
    h = gen()
    for x in map(str, h):
        break
    show("map", h, x)
    h = gen()
    for x in filter(None, h):
        break
    show("filter", h, x)
    h = gen()
    for x in enumerate(h):
        break
    show("enumerate", h, x)
    h = gen()
    for x in (y + 1 for y in h):
        break
    show("genexp", h, x)
    h = gen()
    show("any", h, any(x == 2 for x in h))
    h = gen()
    show("all", h, all(x < 2 for x in h))
    h = gen()
    show("in", h, 2 in h)
    h = gen()
    try:
        functools.reduce(lambda a, b: a // (2 - b), h)
    except ZeroDivisionError:
        show("reduce", h, None)
    h = gen()
    try:
        a, b = h
    except ValueError:
        show("unpack", h, None)
    h = endless()
    show("endless", h, list(itertools.islice(h, 3)))
    show("endless takewhile", h, list(itertools.takewhile(lambda x: x < 6, h)))


f()
