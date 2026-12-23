# error: 11:20: e is unbound here: an except clause's `as` name is deleted at the end of the clause (CPython raises NameError); assign it to another variable inside the clause
def f(xs: list[int]) -> str:
    while True:
        try:
            print(xs[0])
            s = "a"
            break
        except IndexError as e:
            s = "b"
            break
    return s + str(e)
