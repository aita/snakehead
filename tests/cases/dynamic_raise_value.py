# snakehead: mode=python
# `raise x` and `raise x from y` of values whose types only the run knows
class E(Exception):
    def __init__(self, m="d"):
        super().__init__(m)
        self.m = m


class P:
    def error(self, m):
        return E(m)

    def go(self, x):
        if x == 0:
            raise self.error("zero")
        if x == 1:
            raise pick(x)
        raise pick(x) from pick(0)


def pick(x):
    return [KeyError("k"), E("one"), ValueError("two"), 5, None][x]


for i in range(5):
    try:
        P().go(i)
    except (E, ValueError, TypeError) as e:
        print(type(e).__name__, e, repr(e.__cause__), e.__suppress_context__)


def again(e):
    raise e


try:
    try:
        [].pop()
    except IndexError as z:
        again(z)
except IndexError as e:
    print(e, e.__context__)


def caused(c):
    try:
        raise ValueError("v") from c
    except ValueError as e:
        return repr(e.__cause__), e.__suppress_context__
    except TypeError as e:
        return str(e)


print(caused(None), caused(KeyError(1)), caused(3))
