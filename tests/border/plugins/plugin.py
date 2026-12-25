# snakehead: dynamic
class Shape:
    def __init__(self, name, sides=4):
        self.name = name
        self.sides = sides
        self.tags = []
    def area(self, k, scale=1, *more, unit="cm"):
        return (self.sides * k * scale + sum(more), unit)
    @property
    def title(self):
        return self.name.upper()
    @title.setter
    def title(self, v):
        self.name = v.lower()
    def __repr__(self):
        return f"<Shape {self.name}>"
    def __eq__(self, other):
        return isinstance(other, Shape) and other.name == self.name
    def __hash__(self):
        return hash(self.name)
class Plain:
    pass
def add(a, b=10):
    return a + b
def fill(xs):
    xs.append(len(xs))
    xs[0] = "first"
    xs.extend([1, [2, 3]])
    return xs
def same(a, b):
    return (a is b, a == b, type(a) is list, id(a) == id(b))
def use(o):
    o.total += 5
    o.add(7)
    o.extra = o.total
    return (o.total, o.name, repr(o), o.items, [x for x in o.items])
def walk(xs):
    out = []
    for x in xs:
        out.append(x)
    return out
def fail(x):
    raise ValueError("no " + str(x))
def catch(f):
    try:
        return f()
    except KeyError as e:
        return ("caught", e.args, str(e))
def call_back(f, xs):
    return [f(x) for x in xs]
def cycle():
    xs = [1, 2]
    xs.append(xs)
    return xs
kept = []
def keep(x):
    kept.append(x)
    return kept
def rec(f, n):
    return 0 if n == 0 else 1 + f(rec, n - 1)
def compare(a):
    return (a == [1, "a", 2.5], [1, "a", 2.5] == a, a != [1], a + [3], [0] + a, 2.5 in a, a[1:], sorted([3, 1, 2]), len(a), str(a), bool(a), f"{a}", hash((1, "a", 2.5)))
def churn(make, n):
    held = []
    for i in range(n):
        o = make(str(i))
        o.items.append([i, (i, str(i))])
        if i % 100 == 0:
            held.append(o)
    return held
def exports():
    return (add, fill, same, Shape("sq"), use, walk, fail, catch, call_back, cycle, keep, rec, compare, Shape, churn)
