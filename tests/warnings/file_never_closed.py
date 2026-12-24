"""A named file with no `with` and no close(): when it is closed differs from CPython."""

def a(p: str) -> str:
    f = open(p)
    return f.read()


def b(p: str) -> None:
    f = open(p)
    for line in f:
        print(line)
    g = open(p)
    g.close()
    with open(p) as h:
        h.read()


def c(p: str) -> object:
    f = open(p)
    return f


print(a("/dev/null"))
b("/dev/null")
f = open("/dev/null")
print(f.read(), c("/dev/null") is None)
