from collections.abc import Callable


def show(f: Callable[[], None]) -> None:
    """str() and repr() of an exception whose class this module does not know."""
    try:
        f()
    except Exception as e:
        try:
            print(e, str(e), repr(e), f"{e} {e!r}", [str(e)])
        except LookupError as x:
            print("its __str__ raised", type(x).__name__, x)
        print("context", e.__context__, str(e.__cause__))


def order(f: Callable[[], None]) -> str:
    try:
        f()
    except ValueError as e:
        return "<" + str(e) + "|" + repr(e) + ">"
    return "none"
