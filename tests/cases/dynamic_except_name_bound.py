# snakehead: mode=python
# The name of an except clause, which the program binds elsewhere too.
def f(xs):
    e = 0
    for x in xs:
        try:
            e += int(x)
        except ValueError as e:
            print("bad", e, type(e).__name__)
            e = -1
        except TypeError as t:
            print("type", t)
    return e


print(f(["1", "2", None]))
try:
    print(f(["1", "x"]))
except UnboundLocalError as z:
    print(z)
for e in [1, 2]:
    print(e)
try:
    {}["k"]
except KeyError as e:
    print(repr(e), e.args)
e = [3]
print(e)


def g(e):
    try:
        return e / 0
    except ZeroDivisionError as e:
        return str(e)


print(g(1))


def broken():
    e = 1
    for i in range(3):
        try:
            if i: raise ValueError(i)
        except ValueError as e:
            if i == 1: continue
            break
    try:
        return e
    except UnboundLocalError as z:
        return str(z)
print(broken())


def outer():
    try:
        raise ValueError("a")
    except ValueError as e:
        g = lambda: e
        print(g())
    try:
        g()
    except NameError as z:
        print(z)
    e = 5
    print(g())
outer()
def two():
    e = 1
    with open("/dev/null") as f:
        while True:
            try:
                raise ValueError("b")
            except ValueError as e:
                try:
                    raise KeyError("c") from e
                except KeyError as e:
                    print(repr(e))
                try:
                    print(e)
                except NameError as z:
                    print(z)
                break
    try:
        print(e)
    except UnboundLocalError as z:
        print(z)
two()


try:
    x = 1 / 0
except ZeroDivisionError as err:
    msg = err
    err = "again"
print(repr(msg))
try:
    err
except NameError as z:
    print(z)
for i in range(3):
    try:
        if i == 1:
            raise KeyError(i)
        val = i
    except KeyError as val:
        print("k", val)
        if i > 5: break
    try:
        print("val", val)
    except NameError as z:
        print(z)
