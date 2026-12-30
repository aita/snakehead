import itertools
from collections.abc import Generator


def gen() -> Generator[int, None, str]:
    yield 1
    yield 2
    yield 3
    return "end"


def echo() -> Generator[int, int | None, None]:
    got = yield 0
    while got is not None:
        got = yield got + 1


print(list(itertools.islice(gen(), 2)), list(itertools.pairwise(gen())), list(itertools.takewhile(lambda x: x < 3, gen())))
g = echo()
for x in itertools.islice(g, 1):
    print(x)
print(g.send(4))
h = gen()
for x in itertools.chain(h, gen()):
    break
print(next(h))
