# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Containers that hold themselves, compared: CPython's RecursionError (its text tells the C stack
# used, so only the class is printed), and the program goes on; an item that is the same object
# is equal without being compared.
def lists():
    a = []
    a.append(a)
    b = []
    b.append(b)
    return a, b


def dicts():
    a = {}
    a["k"] = a
    b = {}
    b["k"] = b
    return a, b


def tuples():
    a, b = lists()
    return (a,), (b,)


def mixed():
    a = [1]
    a.append({"x": (a,)})
    b = [1]
    b.append({"x": (b,)})
    return a, b


def show(what, f):
    try:
        print(what, f())
    except RecursionError as e:
        print(what, type(e).__name__)


def main():
    for ordered, make in [(True, lists), (False, dicts), (True, tuples), (True, mixed)]:
        a, b = make()
        show("==", lambda: a == b)
        show("!=", lambda: a != b)
        show("in", lambda: a in [b])
        if ordered:
            show("<", lambda: a < b)
            show(">=", lambda: a >= b)
    deep, other = [], []
    for i in range(80):
        deep, other = [deep], [other]
    print(deep == other, deep < other, deep <= other)
    a, b = lists()
    show("self", lambda: a == a)
    show("index", lambda: [b].index(a))
    show("items", lambda: [a, 1] == [a, 1])
    show("again", lambda: [1, [2]] == [1, [2]])


main()
