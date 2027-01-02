# snakehead: mode=python
from itertools import islice
def gen():
    z = 1
    while 1:
        z = z * 3 if z % 2 else "x"
        yield z
def take(n):
    return list(islice(gen(), n))
def pairs(xs):
    for x in xs:
        yield x
print(take(1), list(islice(pairs([1, "a", None]), 1, None)), sorted(islice(pairs([3, 1, 2]), 2)))
