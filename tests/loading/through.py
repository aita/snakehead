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
    """The limit's own number of calls, of both sides together: where both are on the VM."""
    print(most(both.own), most(both.deep), most(sides.own))
    print(sides.catch(both.deep, 100000), both.deep(300), sides.catch(both.own, 100000), both.own(900))
    sys.setrecursionlimit(300)
    print(most(both.own), most(both.deep), most(sides.own), sys.getrecursionlimit())
    try:
        both.raises()
    except Exception as e:
        print(isinstance(e, both.Kept), e, e.n, e.args)


def deep():
    """The same where a side is compiled to C++, which reckons the limit in bytes of the stack (docs/design/recursion-limit.md): a
    quarter of the limit's depth is there, before an error and after it, and what no stack holds is the error."""
    for limit in (1000, 300):
        sys.setrecursionlimit(limit)
        for f in (both.own, both.deep, sides.own):
            print(limit, sides.catch(f, limit // 4), sides.catch(f, 1000000), sides.catch(f, limit // 4), sys.getrecursionlimit())
    try:
        both.raises()
    except Exception as e:
        print(isinstance(e, both.Kept), e, e.n, e.args)


def main():
    what = sys.argv[2]
    if what == "depths":
        depths()
    elif what == "deep":
        deep()
    elif what == "through":
        print(both.outer(sides.boom))
    elif what == "cause":
        both.again()
    else:
        both.raises()


main()
