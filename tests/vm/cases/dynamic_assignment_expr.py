# snakehead: mode=python
def f(x):
    if (n := len(x)) > 2 and (m := n + 1):
        return [n, m, n + (n := 1) + n]
    return [y := 1, y, x + (x := [5]) + x]


g = 5
print(f([1, 2, 3]), f([1]))
print(g + (g := 2) + g)
while (g := g + 1) < 5:
    print(g)
print([(k := v) for v in range(3)], k)
if v := None:
    print("no")
print(v or (v := 3), v and (v := 4), v)
fn = lambda a: (b := a) + b
print(fn(2))


def h():
    if False and (q := 1):
        pass
    try:
        print(q)
    except UnboundLocalError as e:
        print(e)


h()


class Box:
    def __init__(self, n):
        self.n = n


def stores():
    i = 0
    xs = [10, 20, 30]
    xs[i] += (i := 2)
    xs[i] = (i := 1)
    a = Box(1)
    old = a
    a.n += (a := Box(5)).n
    old.n = (old := a).n + 1
    print(xs, i, a.n, old.n)
    print("{} {}".format(i, (i := 4)), "%s %s" % (i, (i := 5)))
    print([(n := v) + n for v in xs])


stores()
