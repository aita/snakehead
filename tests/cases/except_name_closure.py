"""A closure that reads an except clause's `as` name: CPython deletes the name at the end of the
clause, however it is left, so a call of the closure after it raises NameError."""
from typing import Callable


def ret_closure() -> Callable[[], str]:
    try:
        raise KeyError("k")
    except KeyError as e:
        def g() -> str:
            return repr(e)
        print(g())
        return g


def lam() -> list[str]:
    out: list[str] = []
    fs: list[Callable[[], str]] = []
    for i in range(2):
        try:
            raise ValueError(str(i))
        except ValueError as e:
            fs.append(lambda: str(e))
            out.append(fs[-1]())
    for f in fs:
        try:
            out.append(f())
        except NameError as ex:
            out.append(str(ex))
    return out


def direct() -> str:
    try:
        raise ValueError("d")
    except ValueError as e:
        s = str(e)
        def g() -> str:
            return str(e) + s
        t = g() + str(e)
    return t


g = ret_closure()
try:
    print(g())
except NameError as ex:
    print("NE", ex)
print(lam())
print(direct())
