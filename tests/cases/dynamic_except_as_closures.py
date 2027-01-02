# snakehead: mode=python
def f():
    s = 5

    def rd():
        return s

    try:
        raise ValueError("s")
    except ValueError as s:
        print(s, rd())
    try:
        print(rd())
    except NameError as e:
        print(e)


def k():
    s = 1

    def up():
        nonlocal s
        s = 7

    try:
        raise ValueError("s")
    except ValueError as s:
        up()
        print(s)
    try:
        print(s)
    except NameError as x:
        print(x)


f()
k()


def m():
    s = 0

    def rd():
        return repr(s)

    for i in range(2):
        s = 10 + i
        print(rd())
        try:
            raise ValueError(i)
        except ValueError as s:
            print(rd())


m()
