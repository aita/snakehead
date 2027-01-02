# snakehead: mode=python
"""Functions that no call by name reaches, but something else does: a str, a property, a special method, a
callback, a pattern, a base class. Those that nothing names do not run, here or in CPython."""
import operator


class Tool:
    def __init__(self, n):
        self.n = n
        self.log = [n]

    def by_str(self, x):
        self.log = x
        return "by_str"

    def by_caller(self, x):
        self.n = x
        return "by_caller"

    @property
    def size(self):
        return self.n

    @size.setter
    def size(self, v):
        self.n = v

    def key(self, x):
        self.n = str(x)
        return -x

    def __len__(self):
        self.n = 4.5
        return 3

    def __contains__(self, x):
        self.log = None
        return True

    def hook(self):
        return "base"

    def run_hook(self):
        return self.hook()

    @staticmethod
    def never(x):
        Tool.shared = x

    def nor_this(self, x):
        self.n = [x]
        self.nor_that(x)

    def nor_that(self, x):
        self.log = {x: self.nor_this}


class Sub(Tool):
    def hook(self):
        self.n = None
        return "sub"


def unused(x):
    global count
    count = [x]


def handler(x):
    global count
    count = str(x)
    return x


def last(xs):
    return len(xs) - 1


count = 1
rest = [1, 2, 3]
del rest[last(rest)]
print(rest)
t = Tool(2)
print(t.n, t.log, count)
print(getattr(t, "by_str")("new"), t.log)
print(operator.methodcaller("by_caller", 1.5)(t), t.n, t.size)
t.size = "large"
print(t.size, sorted([1, 3, 2], key=t.key), t.n)
print(len(t), t.n, 5 in t, t.log)
print(Sub(1).run_hook(), t.run_hook())
table = {"h": handler}
print(table["h"](7), count, hasattr(t, "never"), hasattr(t, "missing"))
match t:
    case Tool(hook=h):
        print(h())
