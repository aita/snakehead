# snakehead: mode=python
# An iterator of dynamic code given to functions of itertools, in a module that is loaded: walked as far as they go
import itertools


def gen():
    for i in range(6):
        yield i


def f(make):
    h = make()
    out = [list(itertools.takewhile(lambda x: x < 2, h)), next(h, "ENDED")]
    h = make()
    for x in map(str, itertools.chain(h, [9])):
        out.append(x)
        break
    out.append(next(h, "ENDED"))
    for x in itertools.pairwise(h):
        out.append(x)
    out.append([p for p in itertools.product(make(), [1])][:2])
    h = make()
    for x in itertools.batched(h, 2):
        out.append(x)
        break
    out.append(next(h, "ENDED"))
    print(out)


f(gen)
f(lambda: iter([5, 6, 7]))
f(lambda: map(lambda x: x * 2, [0, 1, 2]))
