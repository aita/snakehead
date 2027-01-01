# snakehead: mode=python
"""An exception's args, __cause__, __context__ and __suppress_context__ read and assigned in dynamic code."""


class E(Exception):
    pass


class Coded(Exception):
    def __init__(self, code):
        super().__init__("coded", code)
        self.code = code


def read(x):
    return (repr(x.__cause__), repr(x.__context__), x.__suppress_context__, x.args)


def assign(x, name, value):
    try:
        setattr(x, name, value)
    except (TypeError, AttributeError) as t:
        return type(t).__name__ + " " + str(t)
    return read(x)


def raised(which):
    try:
        try:
            raise KeyError("k")
        except KeyError as k:
            if which == 0:
                raise E("x") from k
            if which == 1:
                raise ValueError("x") from k
            raise Coded("x") from k
    except Exception as x:
        return x


def change(e, args):
    e.args = args
    return (str(e), repr(e), e.args)


for i, e in enumerate((E("a"), ValueError("a"), Coded("a"))):
    print(read(e), change(e, (e.args[0] + "b",)), change(e, [1, 2]), change(e, "xy"), change(e, ()))
    x = raised(i)
    print(read(x))
    print(assign(x, "__cause__", None))
    print(assign(x, "__context__", ValueError("v")), assign(x, "__cause__", OSError(2, "gone")))
    print(assign(x, "__suppress_context__", False))
    print(assign(x, "__cause__", 3), assign(x, "__context__", "s"), assign(x, "args", 3))
c = Coded(5)
c.code = 6
print(c.code, c.args)
