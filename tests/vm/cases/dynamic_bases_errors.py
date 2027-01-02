# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A mixin before an exception class, and bases with special methods."""
class Mixin:
    def text(self):
        return "mixin " + str(self)


class Bad(Mixin, ValueError):
    pass


class Worse(Bad):
    pass


for k in [Bad, Worse, ValueError]:
    try:
        raise k("no")
    except Bad as e:
        print("Bad", type(e).__name__, e.text(), e.args)
    except ValueError as e:
        print("ValueError", e)
try:
    raise Bad(1, 2)
except ValueError as e:
    print(e.args, isinstance(e, Mixin))


class Ctx:
    def __enter__(self):
        print("in")
        return self

    def __exit__(self, *a):
        print("out", a[0].__name__ if a[0] else None)
        return True


class Items:
    def __init__(self, xs):
        self.xs = xs

    def __iter__(self):
        return iter(self.xs)

    def __len__(self):
        return len(self.xs)

    def __eq__(self, o):
        return isinstance(o, Items) and self.xs == o.xs

    def __hash__(self):
        return 7


class Both(Ctx, Items):
    pass


with Both([1, 2]) as b:
    print(list(b), len(b), b == Both([1, 2]), b == Items([1, 2]), Items([1, 2]) == b, hash(b), {b: 1}[Items([1, 2])])
    raise KeyError("x")


