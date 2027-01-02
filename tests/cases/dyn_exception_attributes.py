# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An object of a program's exception class takes attributes after __init__, by a name written or made as it runs


class Plain(OSError):
    pass


class WithInit(ValueError):
    def __init__(self, code):
        super().__init__(f"code {code}")
        self.code = code


class Below(WithInit):
    pass


def mark(e, name, v):
    setattr(e, name, v)
    return e


def main():
    for e in [Plain(2, "no"), WithInit(3), Below(4)]:
        e.note = "n"
        mark(e, "_che" + "ck", [1])
        print(type(e).__name__, e, e.args, e.note, e._check, getattr(e, "_ch" + "eck"), hasattr(e, "zz"), vars(e))
    try:
        try:
            raise mark(Below(5), "where", "here")
        except ValueError as x:
            x.where += "!"
            raise
    except WithInit as y:
        print(y.where, y.code, y)
        y.code = 6
        print(vars(y), y.__dict__ == vars(y))


class Ended(StopIteration):
    pass


class Exit(SystemExit):
    pass


class Coded(SystemExit):
    code = 5


class Read(StopIteration):
    @property
    def value(self):
        return "own"


class Named(ValueError):
    @property
    def args(self):
        return "own"


# ... set by __init__, on every path or on some
class Held(ValueError):
    def __init__(self, m):
        super().__init__(m)
        self.args = ("held", m)


class Partly(OSError):
    def __init__(self, n):
        super().__init__("partly")
        self.errno = n
        if n > 5:
            self.strerror = [n]
            self.filename = n


class Ended2(StopIteration):
    def __init__(self, n):
        self.value = [n]
        self.args = (1,)
        self.n = n


def show(e):
    print(type(e).__name__, str(e), e.args, vars(e))


# What CPython's own classes hold for their objects is set there, and is no attribute of the object's dict
def of_the_base():
    e = Below(1)
    for i in range(2):
        e.args = ("changed", i)
        e.__cause__ = KeyError(i)
        e.__suppress_context__ = False
        show(e)
        print(repr(e.__cause__), e.__suppress_context__)
        e.free = i
    for name, v in [("args", [1, 2]), ("__cause__", None), ("__context__", KeyError("k")), ("__traceback__", None)]:
        mark(e, name[:3] + name[3:], v)
        show(e)
    print(e.__cause__, repr(e.__context__), e.__suppress_context__)
    for name, v in [("args", 1), ("__cause__", 1), ("__context__", "c"), ("__traceback__", 1), ("__suppress_context__", 1)]:
        try:
            mark(e, name, v)
        except TypeError as x:
            print(x)
    e.value, e.errno = 3, 4  # (no names of a ValueError's)
    e.add_note = lambda t: print("mine", t)
    e.add_note("n")
    print(e.value, e.errno, sorted(vars(e)))


def of_an_os_error():
    e = Plain("only")
    show(e)
    print(e.errno, e.strerror, e.filename)
    for name, v in [("errno", 5), ("strerror", "five"), ("filename2", "g"), ("filename", None), ("filename", "f")]:
        mark(e, name, v)
        show(e)
    e.free = 1
    e.errno = 6
    print(e.errno, e.strerror, e.filename, e.filename2, e.args, vars(e))
    e = Plain(2, "no", "f")
    e.filename = None
    show(e)


def of_an_end():
    e = Ended(1)
    e.value = [2]
    e.code = 3
    print(e.value, e.args, vars(e))
    x = Exit("text")
    x.free = 1
    x.code = 3
    print(x.code, x, x.args, vars(x))
    c = Coded(1)
    c.code = 7
    print(c.code, Coded.code, vars(c))
    for x in [Exit(2), Exit(1, 2), Exit(), Ended(2), Ended(1, 2)]:
        name = "code" if isinstance(x, SystemExit) else "value"
        x.args = (5,)
        print(getattr(x, name), x, x.args)
        x.args = (6,)
        print(getattr(x, name))
        setattr(x, name, 7)
        print(getattr(x, name), x.args, vars(x))
    r = Read(1)
    try:
        r.value = 3
    except AttributeError as y:
        print(y)
    print(r.value, vars(r))


def of_own_init():
    for e in [Held("m"), Partly(2), Partly(7), Ended2(3), Named(4)]:
        print(type(e).__name__, str(e), repr(e), e.args, vars(e))
    print(Partly(2).errno, Partly(2).strerror, Partly(7).strerror, Ended2(3).value)


main()
of_own_init()
of_the_base()
of_an_os_error()
of_an_end()
