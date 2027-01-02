"""Special methods, a method that calls itself on others, and one that a generator overrides."""


# snakehead: mode=python
class Base:
    def __enter__(self):
        pass

    def __exit__(self, *a):
        pass

    def __getitem__(self, k):
        pass

    def __call__(self, x):
        pass

    def __add__(self, o):
        pass

    def use(self):
        with self as s:
            print("with", s)
        print(self[1], self + 3)
        try:
            with self:
                raise ValueError("v")
        except ValueError as e:
            print("through", e)


class Node:
    def __init__(self, kids=()):
        self.kids = list(kids)

    def walk(self, f):
        for k in self.kids:
            k.walk(f)

    def total(self):
        r = self.walk(print)
        return r

    def step(self):
        pass

    def steps(self):
        return [k.step() for k in self.kids] + [self.step()]


class Task:
    def items(self):
        pass

    def fallback(self, default=None):
        return default

    def all(self):
        return list(self.items() or [])

    def each(self):
        for x in self.items() or ():
            print("item", x)
