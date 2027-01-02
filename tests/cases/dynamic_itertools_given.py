# snakehead: mode=python
import itertools


class Bag:
    def __init__(self, xs):
        self.xs = xs

    def __iter__(self):
        return iter(self.xs)


class Row:
    def __getitem__(self, i):
        if i > 3:
            raise IndexError(i)
        return i * i


def take(v, n):
    try:
        print(list(itertools.islice(v, n)), list(itertools.pairwise(v)))
    except TypeError as e:
        print("TypeError", e)


for v in [[1, 2, 3], (4, 5), "abc", {"a": 1, "b": 2}, range(4), Bag([7, 8]), Row(), 5, None, 1.5]:
    take(v, 2)


def changed():
    xs = [1, 2]
    xs = xs if len(xs) else None
    out = []
    for x in itertools.islice(xs, 6):
        out.append(x)
        if len(xs) < 5:
            xs.append(x * 10)
    print(out)


changed()


def bad():
    yield 1
    raise ValueError("bad")


def raising(g):
    try:
        for x in itertools.takewhile(lambda x: True, g):
            print(x)
    except ValueError as e:
        print("ValueError", e)


raising(bad())
raising(bad() if len("a") else None)
