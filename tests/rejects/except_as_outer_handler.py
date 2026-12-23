# error: 11:15: e may be unbound here
def f() -> None:
    e = ValueError("first")
    try:
        try:
            raise ValueError("b")
        except ValueError as e:
            pass
        raise KeyError("k")
    except KeyError:
        print(e)


f()
