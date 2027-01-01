# snakehead: mode=python
"""A function called in a module-level except clause assigns the clause's name through `global`."""

e = None


def set_e(x):
    global e
    e = x


try:
    raise ValueError(1)
except ValueError as e:
    print(repr(e))
    set_e("w")
    print(repr(e))
    set_e([e])
    print(e)


def show():
    try:
        print("still", e)
    except NameError as n:
        print("gone", n)


show()
set_e(3)
show()
