"""How deep the calls of a program and of a module that it loads go together, and the traceback of an exception that
goes through both (tests/loading_test.py): python through.py DIR WHAT."""
import importlib
import sys

import sides

sys.path.insert(0, sys.argv[1])
both = importlib.import_module("both")


def most(f):
    for n in range(1, 2000):
        if isinstance(sides.catch(f, n), str):
            return n
    return 0


def depths():
    print(most(both.own), most(both.deep), most(sides.own))
    print(sides.catch(both.deep, 100000), both.deep(300), sides.catch(both.own, 100000), both.own(900))
    sys.setrecursionlimit(300)
    print(most(both.own), most(both.deep), most(sides.own), sys.getrecursionlimit())
    try:
        both.raises()
    except Exception as e:
        print(isinstance(e, both.Kept), e, e.n, e.args)


def main():
    what = sys.argv[2]
    if what == "depths":
        depths()
    elif what == "through":
        print(both.outer(sides.boom))
    elif what == "cause":
        both.again()
    else:
        both.raises()


main()
