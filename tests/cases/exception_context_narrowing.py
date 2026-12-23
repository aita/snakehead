"""An exception's __context__ and __cause__ narrowed by `is not None`, as a field is: in an if, a
conditional expression and a loop down the chain."""
def chain() -> None:
    try:
        try:
            try:
                raise KeyError("a")
            except KeyError:
                raise ValueError("b")
        except ValueError as v:
            raise TypeError("c") from v
    except TypeError as e:
        if e.__context__ is not None:
            print(repr(e.__context__), repr(e.__context__.__context__))
        print(repr(e.__cause__.__context__) if e.__cause__ is not None else "none")
        c = e.__cause__
        while c is not None:
            print("cause chain", repr(c))
            c = c.__context__


e: BaseException = ValueError("a")
if e.__context__ is not None:
    print(repr(e.__context__.__context__))
else:
    print("no context")
chain()
