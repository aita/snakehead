# error: 9:9: `as e` rebinds the name of the enclosing except clause, which a function made in that clause reads
def f() -> None:
    try:
        raise ValueError("outer")
    except ValueError as e:
        g = lambda: e
        try:
            raise KeyError("inner")
        except KeyError as e:
            print(repr(e))
        print(repr(g()))


f()
