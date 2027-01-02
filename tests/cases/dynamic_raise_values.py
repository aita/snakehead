# snakehead: mode=python
"""`raise` of what is no exception: a TypeError where it runs, as in CPython."""


class Plain:
    pass


def read(n):
    if n < 0:
        raise "Length Error"
    return n


def attempt(what):
    try:
        if what == 0:
            raise "text"
        if what == 1:
            raise 5
        if what == 2:
            raise Plain()
        if what == 3:
            raise Plain
        if what == 4:
            raise ("a", "b")
        if what == 5:
            raise ValueError("a real one") from "text"
        if what == 6:
            raise "text" from ValueError("cause")
        if what == 7:
            raise [ValueError("in a list")]
        if what == 8:
            raise None
        if what == 9:
            raise f"computed {what}"
    except TypeError as e:
        return f"TypeError: {e}"
    except ValueError as e:
        return f"ValueError: {e}"
    return "nothing"


print(read(3))
try:
    read(-1)
except TypeError as e:
    print(e, e.__cause__)
for i in range(11):
    print(i, attempt(i))
raise "at the end"
