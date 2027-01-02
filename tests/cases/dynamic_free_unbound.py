# snakehead: mode=python
def f(c):
    def rd():
        return e

    try:
        print(rd())
    except NameError as x:
        print(type(x).__name__, x)
    if c:
        e = 5
    try:
        print(rd())
    except NameError as x:
        print(type(x).__name__, x)
    e = 6
    print(rd(), (lambda: e)())


f(1)
f(0)


def g():
    e = 1

    def up():
        nonlocal e
        e += 1
        return e

    print(up())
    try:
        raise ValueError("a")
    except ValueError as e:
        pass
    try:
        print(up())
    except NameError as x:
        print(type(x).__name__, x)
    try:
        print([e for _ in range(2)])
    except NameError as x:
        print(type(x).__name__, x)


g()
def h():
    e = 5

    def rd():
        return e

    print(rd())
    try:
        raise ValueError("x")
    except ValueError as e:
        print(e)
    try:
        print(rd())
    except NameError as x:
        print("NameError", x)


h()
