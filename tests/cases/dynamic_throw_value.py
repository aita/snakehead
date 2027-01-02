# snakehead: mode=python
"""g.throw(exception, value) of the signature of old: an exception takes no value beside it."""


def g():
    try:
        yield 1
    except ValueError as e:
        yield e.args


def says(*args):
    x = g()
    next(x)
    try:
        print(x.throw(*args))
    except Exception as e:
        print(type(e).__name__ + ":", e)


says(NameError("Error"), "error")
says(ValueError("a"), None)
says(ValueError("a"), None, None)
says(ValueError("a"))
says(NameError("b"))
says()
says(1, 2, 3, 4)
