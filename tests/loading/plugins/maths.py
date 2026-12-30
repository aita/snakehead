import math
from collections import defaultdict
from functools import reduce

import hello


def area(r):
    return round(math.pi * r * r, 3)


def words(text):
    d = defaultdict(int)
    for w in text.split():
        d[w] += 1
    return dict(d)


def register(app):
    print(words("a b a"), reduce(lambda a, b: a + b, [1, 2, 3]), hello.COUNT)
    hello.bump()
    return app.add("area", area)
