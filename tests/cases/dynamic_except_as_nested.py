# snakehead: mode=python
def f(n):
    try:
        raise ValueError("outer")
    except Exception as e:
        print(type(e).__name__, e.args[0], str(e))
        try:
            if n:
                raise KeyError("inner")
        except KeyError as e:
            print(repr(e), repr(e.__context__))
        try:
            print(repr(e))
        except UnboundLocalError as x:
            print("unbound", x)
    try:
        print(e)
    except UnboundLocalError as x:
        print("unbound", x)


def g():
    try:
        raise ValueError("a")
    except ValueError as e:
        for i in range(2):
            try:
                raise KeyError(i)
            except KeyError as e:
                print(repr(e))
        print("end")


def h():
    try:
        raise ValueError("a")
    except ValueError as e:
        try:
            raise KeyError("b") from e
        except KeyError as e:
            print(repr(e.__cause__))
        raise


f(1)
f(0)
g()
try:
    h()
except ValueError as e:
    print(repr(e))


def k(n):
    try:
        raise ValueError("a")
    except ValueError as e:
        try:
            print(e.args[0])
            raise KeyError("m")
        except KeyError as m:
            if n:
                try:
                    raise IndexError("i")
                except IndexError as e:
                    print(repr(e), repr(m))
            else:
                print(repr(e))
        try:
            print(repr(e))
        except NameError as x:
            print(x)


k(0)
k(1)
def m():
    try:
        raise ValueError("outer")
    except Exception as e:
        try:
            raise KeyError("inner")
        except Exception as e:
            print(repr(e))
        try:
            print(e)
        except UnboundLocalError as x:
            print("unbound", x)
    print("end")


m()
