# snakehead: mode=python
"""g.throw() and g.close() of a generator in dynamic code, with the value they give, what they raise and its context."""


def loop():
    while True:
        try:
            yield 1
        except ValueError as e:
            print("in", e.args)
            yield 2
        except (TypeError, KeyError) as e:
            print("other", type(e).__name__)


def cleanup(name):
    try:
        yield 1
    finally:
        print("finally", name)


def outer():
    try:
        yield from cleanup("inner")
    finally:
        print("finally outer")


def answers():
    try:
        yield 1
    except GeneratorExit:
        yield 2


def catches():
    try:
        x = yield 1
    except ValueError as e:
        got = yield str(e)
        print("got", got)
        return "returned"
    yield x


def chained():
    try:
        raise KeyError("held")
    except KeyError:
        yield 1


def main():
    g = loop()
    print(next(g), g.throw(ValueError("a", 1)), next(g), g.throw(KeyError("k")), g.throw(TypeError))
    try:
        g.throw(OSError("x"))
    except OSError as e:
        print(repr(e), e.__context__, list(g))
    c = cleanup("closed")
    next(c)
    c.close()
    c.close()
    print(list(c))
    cleanup("not started").close()
    o = outer()
    next(o)
    o.close()
    o = outer()
    next(o)
    try:
        o.throw(ValueError("q"))
    except ValueError as e:
        print(e, e.__context__)
    a = answers()
    next(a)
    try:
        a.close()
    except RuntimeError as e:
        print(e)
    k = catches()
    next(k)
    print(k.throw(ValueError("caught")))
    try:
        k.send("sent")
    except StopIteration as e:
        print("stop", e.value)
    n = catches()
    try:
        n.throw(ValueError("before the start"))
    except ValueError as e:
        print(e, list(n))
    h = chained()
    next(h)
    try:
        h.throw(IndexError("i"))
    except IndexError as e:
        print(repr(e), repr(e.__context__))
    for bad in (3, "x"):
        try:
            next(l := loop())
            l.throw(bad)
        except TypeError as e:
            print(e)
    expr = (x * 2 for x in [1, 2, 3])
    print(next(expr))
    expr.close()
    print(list(expr))


if __name__ == "__main__":
    main()
