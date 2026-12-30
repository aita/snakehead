# error: 12:12: n is unbound here: an except clause's `as` name is deleted at the end of the clause (CPython raises NameError); assign it to another variable inside the clause
n = 7


def f(i: str) -> int:
    # CPython: the clause makes n the function's own, so that this is an UnboundLocalError, not 7
    if i == "":
        try:
            int(i)
        except ValueError as n:
            print(n)
    return n


print(f("x"))
