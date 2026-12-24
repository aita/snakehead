# error: 14:16: e is unbound here: an except clause's `as` name is deleted at the end of the clause (CPython raises NameError); assign it to another variable inside the clause
# (a break out of an except clause deletes the clause's name)


def f(n: int) -> str:
    while True:
        try:
            print(1 // n)
            n -= 1
        except ZeroDivisionError as e:
            print(e)
            break

    return str(e)


print(f(1))
