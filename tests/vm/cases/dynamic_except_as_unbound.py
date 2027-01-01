# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An except clause's `as` name: the function's own (or the module's) outside the clause, and unbound there.
err = "module"


def show():
    try:
        return err
    except NameError as x:
        return str(x)


for i in ("1", "x", "2"):
    try:
        int(i)
    except ValueError as err:
        print("in", err, show())
    print(show())
    try:
        print(err)
    except NameError as x:
        print(x)
try:
    raise KeyError("k")
except KeyError as err:
    try:
        raise ValueError("v")
    except ValueError as err:
        print(repr(err))
    try:
        print(err)
    except NameError as x:
        print(type(x).__name__)
try:
    print(err)
except NameError as x:
    print(x)


def f(i):
    try:
        try:
            int(i)
        except ValueError as e:
            raise TypeError("again") from e
    except TypeError as e:
        m = str(e)
    try:
        return m, e
    except UnboundLocalError as e:
        return str(e), type(e).__name__


def g(xs):
    out = []
    for x in xs:
        try:
            out.append(int(x))
        except ValueError as e:
            out.append(len(str(e)))
            continue
        finally:
            out.append("f")
        try:
            out.append(e)
        except NameError as e2:
            out.append(type(e2).__name__)
    return out


def h(i):
    try:
        int(i)
    except ValueError as e:
        return (lambda: str(e))()
    return None


e = "module"
print(f("x"), f("1"), g(["1", "x", "2"]), h("x"), h("2"), e)


n = 7


def gen(i):
    try:
        yield int(i)
    except ValueError as n:
        yield str(n)
    yield n


class C:
    n = 3

    def m(self, i):
        try:
            int(i)
        except ValueError as n:
            return [n for n in (1, 2)], str(n)
        return n


for k in ("1", "x"):
    it = gen(k)
    print(next(it))
    try:
        print(next(it))
    except NameError as e:
        print(type(e).__name__, e)
    try:
        print(C().m(k))
    except NameError as e:
        print(type(e).__name__, e)
