# snakehead: mode=python
# A local that names an attribute a built-in type has not: the AttributeError comes where it is read, called or not
text = "bc"


def never_called(p):
    v = text.items
    return p


def called_later(p):
    v = text.append
    if p:
        return "before"
    return v(1)


def of_list(xs):
    put = xs.append
    put(len(xs))
    other = xs.add
    print("not reached")
    return other(1)


def right(xs):
    put = xs.append
    unused = xs.pop
    up = text.upper
    put(up())
    return xs


for f, x in ((never_called, 1), (called_later, 1), (of_list, [1]), (right, [1])):
    try:
        print(f(x))
    except AttributeError as e:
        print(type(e).__name__, e)
