import sys

if len(sys.argv) > 50:
    s = "a"
    n = 1
    xs = [1]


def f() -> None:
    global s
    s += "b"


def g() -> None:
    global n
    n += 1


def h() -> None:
    global xs
    xs += [2]


for k in (f, g, h):
    try:
        k()
    except NameError as e:
        print(e)


def inner() -> None:
    global n
    try:
        n *= 2
    except NameError as e:
        print("inner", e)
    n = 5
    n -= 1
    print(n)


inner()
g()
